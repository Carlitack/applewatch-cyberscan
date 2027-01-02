import CoreMotion
import CyberCore
import Foundation
import os
import Survey
import WatchBridge

/// Écran que la montre peut piloter tant qu'il est ouvert.
protocol SurveyStation: AnyObject {
    var status: SurveyStatus { get }
    func perform(_ command: SurveyCommand)
    /// Pose une note à l'endroit retenu, ou visé. Faux si rien n'est lisible.
    func note(_ text: String) -> Bool
}
extension SurveyStation {
    func note(_ text: String) -> Bool { false }
}

/// Consigne affichée pendant un scan, et ce qu'en sent le poignet.
nonisolated struct ScanAdvice: Equatable {
    var text: String, isUrgent: Bool, cue: SurveyCue?
    init(_ text: String, isUrgent: Bool = false, _ cue: SurveyCue? = nil) { self.text = text; self.isUrgent = isUrgent; self.cue = cue }
}

/// Écran de scan à ouvrir. Un nouvel identifiant à chaque fois : rouvrir le même écran en commence un neuf.
nonisolated struct Door: Hashable {
    nonisolated enum Kind: String { case plan, scan, resume, meter }
    let kind: Kind, id = UUID()
    init(_ k: Kind) { kind = k }
    init?(_ c: SurveyCommand) {
        switch c { case .openPlan: kind = .plan; case .openScan: kind = .scan; case .openMeter: kind = .meter; default: return nil }
    }
}

/// Bâtiments et mesures gardés sur l'iPhone, et liaison avec la montre.
@Observable
final class SurveyModel {
    let archive: SurveyArchive
    let isTesting: Bool
    let finder: PlaceFinder
    private(set) var buildings: [Building] = [] { didSet { onBuildingsChange?() } }
    private(set) var measures: [KeptMeasure] = []
    private(set) var captures: [Capture] = []
    /// Scan 3D interrompu, à reprendre ou à effacer.
    private(set) var draft: Draft?
    @ObservationIgnored var onBuildingsChange: (() -> Void)?
    @ObservationIgnored var onStatus: ((SurveyStatus) -> Void)?
    @ObservationIgnored private weak var station: (any SurveyStation)?
    /// L'app est à l'écran et déverrouillée : la montre peut y ouvrir un scan.
    @ObservationIgnored var isVisible = false { didSet { if isVisible != oldValue { statusChanged() } } }
    /// Ouvre un écran de scan. Faux si une fenêtre ouverte le cacherait.
    @ObservationIgnored var onOpen: ((Door) -> Bool)?
    /// Un scan 3D vient d'être terminé et gardé : le scan, sa fiche et l'image de sa maquette.
    @ObservationIgnored var onScan: ((Capture, ScanNote, Data?) -> Void)?
    @ObservationIgnored private var sent: SurveyStatus?
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// Un seul scan s'améliore à la fois.
    @ObservationIgnored var improving: Task<Capture?, any Error>?
    @ObservationIgnored private var straightening: (id: UUID, task: Task<Void, Never>)?
    private let services: AppServices
    #if DEBUG
    @ObservationIgnored private var demonstration: ScanModel?
    #endif

    init(_ s: AppServices, testing: Bool) {
        services = s
        isTesting = testing
        finder = PlaceFinder(testing: testing)
        archive = SurveyArchive(directory: testing ? .temporaryDirectory.appending(path: "Plans-\(UUID())") : .applicationSupportDirectory.appending(path: "Plans"))
        #if DEBUG
        if testing { s.attempt { try archive.save(Building(name: "Bâtiment d'essai", plan: .example)) } }
        #endif
        reload()
        PhotoAlbum.sweep()
        #if DEBUG
        followDemonstration()
        #endif
    }
    #if DEBUG
    /// Simulateurs jumelés : `Scripts/paired-simulators.sh` écrit « scan » dans ce fichier pendant que la montre regarde.
    /// Un fichier plutôt qu'une option de lancement : la montre peut réveiller l'app, et elle démarre alors sans options.
    private func followDemonstration() {
        let order = URL.libraryDirectory.appending(path: "cwSurvey")
        guard FileManager.default.fileExists(atPath: order.path) else { return }
        Task { [weak self] in
            while (try? String(contentsOf: order, encoding: .utf8))?.hasPrefix("scan") != true { try? await Task.sleep(for: .seconds(1)) }
            guard let self else { return }
            let s = ScanModel(self)
            s.demonstrate()
            demonstration = s
            open(s)
            try? "ouvert".write(to: order, atomically: true, encoding: .utf8)
        }
    }
    #endif

    func reload() {
        do { buildings = try archive.load(); measures = try archive.measures(); captures = try archive.loadCaptures(); draft = archive.draft() }
        catch { services.message = error.localizedDescription }
    }
    /// Erreur d'échelle de cet iPhone, apprise des murs déjà vérifiés au mètre.
    var phoneBias: Bias { Bias.learned(buildings.compactMap(\.plan.observedBias)) }
    func building(_ id: UUID) -> Building? { buildings.first { $0.id == id } }
    /// Écrit d'abord sur le disque : l'écran ne montre jamais un plan qui n'est pas gardé.
    func store(_ b: Building) {
        services.attempt {
            try archive.save(b)
            if let i = buildings.firstIndex(where: { $0.id == b.id }) { buildings[i] = b } else { buildings.insert(b, at: 0) }
        }
    }
    func change(_ id: UUID, _ body: (inout Building) throws -> Void) {
        guard var b = building(id) else { return }
        do { try body(&b); store(b) } catch { services.message = error.localizedDescription }
    }
    func delete(_ id: UUID) {
        services.attempt { try archive.delete(id); buildings.removeAll { $0.id == id } }
    }
    // MARK: Scans 3D

    func capture(_ id: UUID) -> Capture? { captures.first { $0.id == id } }
    /// Vrai une fois le scan entier sur le disque. L'image d'aperçu est facultative.
    func store(_ c: Capture, _ skin: Skin, thumbnail: Data?) async -> Bool {
        let archive = archive
        do {
            try await Task.detached(priority: .userInitiated) {
                try archive.save(c, skin)
                if let thumbnail { try? archive.save(thumbnail: thumbnail, for: c.id) }
            }.value
        } catch { report("Le scan n'a pas pu être gardé : \(error.localizedDescription)"); return false }
        captures.insert(c, at: 0)
        return true
    }
    /// Range les photos, le volume et les repères du brouillon avec le scan gardé. `views` : positions tournées comme sa surface.
    func close(into c: Capture, views: [Viewpoint]) async {
        let archive = archive
        do {
            try await Task.detached(priority: .userInitiated) {
                if !views.isEmpty { try archive.take(photos: views.indices.map { archive.draftPhoto($0) }, views, for: c.id) }
                try archive.closeDraft(into: c.id)
            }.value
        } catch { report("Le scan est gardé, mais pas toutes ses photos : \(error.localizedDescription)") }
        draft = archive.draft()
    }
    func saved(_ d: Draft) { draft = d }
    func deleteDraft() { services.attempt { try archive.deleteDraft(); draft = nil } }
    /// Rouvre un scan gardé pour y ajouter ce qui manque. L'original n'est pas touché. Vide en cas d'échec.
    func extend(_ c: Capture) async -> Draft? {
        let archive = archive, fineness = FreeScanModel.Fineness.nearest(c.voxel).rawValue
        do {
            let d = try await Task.detached(priority: .userInitiated) { try archive.extend(c, fineness: fineness) }.value
            draft = d
            return d
        } catch { report("Ce scan n'a pas pu être rouvert : \(error.localizedDescription)"); deleteDraft(); return nil }
    }
    func renameCapture(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, let i = captures.firstIndex(where: { $0.id == id }) else { return }
        var c = captures[i]
        c.name = String(n.prefix(60))
        services.attempt { try archive.save(c); captures[i] = c }
        change(id) { $0.name = c.name }
    }
    /// Pose un scan sur la carte, ou oublie son endroit.
    func setPlace(_ id: UUID, _ g: Georeference?) {
        guard let i = captures.firstIndex(where: { $0.id == id }) else { return }
        var c = captures[i]
        c.place = g
        services.attempt { try archive.save(c); captures[i] = c }
    }
    /// La fiche a pu changer pendant le calcul, avec un nouveau nom : seules ses dimensions suivent.
    func resize(_ card: Capture) throws {
        guard let i = captures.firstIndex(where: { $0.id == card.id }), captures[i].shape == card.shape else { return }
        var now = captures[i]
        now.size = card.size; now.area = card.area; now.points = card.points
        try archive.save(now)
        captures[i] = now
    }
    /// Réglage de l'image ; vide pour laisser faire l'app.
    func setFinish(_ id: UUID, _ f: Finish?) {
        guard let i = captures.firstIndex(where: { $0.id == id }), captures[i].finish != f else { return }
        var c = captures[i]
        c.finish = f
        services.attempt { try archive.save(c); captures[i] = c }
    }
    /// Règle un scan sur une longueur prise au mètre ruban entre deux points, et passe au trajet redressé s'il existe. Le relevé d'origine reste intact.
    func rule(_ id: UUID, measured: Double, _ points: [V3], _ kind: MeasureKind) async -> Bool {
        await stopImproving()
        if let c = capture(id) { await straighten(c) }
        guard await change(id, { try $0.ruled($1, measured: measured, points, kind) }) else { return false }
        calibratePlan(id)
        if let c = capture(id), archive.awaitsPainting(id, c.shape) { await dress(c) }
        return true
    }
    /// Revient au scan tel que l'iPhone l'a relevé.
    func unrule(_ id: UUID) async -> Bool {
        guard await change(id, { try $0.unruled($1) }) else { return false }
        calibratePlan(id)
        return true
    }
    /// Le plan 3D d'un scan porte le même identifiant, et suit sa taille.
    private func calibratePlan(_ id: UUID) {
        guard building(id) != nil else { return }
        let k = capture(id)?.scale, learned = phoneBias
        change(id) { $0.plan.calibrate(k, otherwise: learned) }
    }
    private func change(_ id: UUID, _ body: @escaping @Sendable (SurveyArchive, Capture) throws -> Capture) async -> Bool {
        guard let old = capture(id) else { return false }
        let archive = archive
        do {
            let c = try await Task.detached(priority: .userInitiated) { let c = try body(archive, old); try archive.save(c); if c.shape != old.shape { try? archive.movePins(id, from: old.shape, to: c.shape) }; return c }.value
            guard let i = captures.firstIndex(where: { $0.id == id }) else { return false }
            captures[i] = c
            return true
        } catch { report(error.localizedDescription); return false }
    }
    /// Prépare la version au trajet redressé, pendant qu'on regarde le scan. Reprend un calcul interrompu.
    func straighten(_ c: Capture) async {
        let before = straightening
        if let before, before.id == c.id, !before.task.isCancelled { return await before.task.value }
        guard archive.awaitsStraight(c.id) else { return }
        let archive = archive, reach = FreeScanModel.Fineness.nearest(c.voxel).reach
        let t = Task.detached(priority: .utility) {
            await before?.task.value
            do { try archive.straighten(c, reach: reach) }
            catch is CancellationError {}
            catch { Logger(subsystem: "com.carlitack.cyberwatch", category: "scan").error("Trajet non redressé : \(error.localizedDescription)") }
        }
        straightening = (c.id, t)
        await t.value
        if straightening?.task == t { straightening = nil }
    }
    /// Un nouveau scan a besoin de tout l'iPhone. Le calcul reprendra à l'ouverture de l'ancien.
    func holdStraightening() { straightening?.task.cancel(); improving?.cancel() }
    /// Garde la réunion de deux scans comme un scan de plus. Les originaux ne sont pas touchés.
    func join(_ a: Capture, _ b: Capture, _ m: Joiner.Match, _ skin: Skin) async -> Bool {
        let c = Capture(name: String("\(a.name.prefix(28)) + \(b.name.prefix(28))"), skin: skin, voxel: max(a.voxel, b.voxel), place: a.place), archive = archive
        do { try await Task.detached(priority: .userInitiated) { try archive.save(c, skin, joining: a, b, m.motion) }.value }
        catch { try? archive.deleteCapture(c.id); report("Le scan réuni n'a pas pu être gardé : \(error.localizedDescription)"); return false }
        if let t = SkinScene.thumbnail(skin) { try? archive.save(thumbnail: t, for: c.id) }
        // Un seul plan 3D pour les deux, avec les meubles vus dans l'un ou l'autre.
        let plan = await Task.detached(priority: .userInitiated) { () -> FloorPlan? in
            let rooms = ((try? archive.unite(rooms: a, b, m.motion, for: c.id)) ?? []).filter(\.isLaid)
            return rooms.isEmpty ? nil : FloorPlan(scans: rooms, place: a.place)
        }.value
        if let plan { store(Building(id: c.id, name: c.name, createdAt: c.createdAt, plan: plan)) }
        captures.insert(c, at: 0)
        settle(a, b)
        if archive.awaitsPainting(c.id) { await dress(c, skin) }
        return true
    }

    /// Donne au plan d'un scan les vraies couleurs de ses meubles et de ses sols. Fait une fois.
    func colour(_ id: UUID) async {
        guard let c = capture(id), let p = building(id)?.plan, p.hues == nil else { return }
        let archive = archive
        let found = await Task.detached(priority: .userInitiated) { (try? archive.loadSkin(c.id, c.shape)).flatMap { p.hues(from: $0, turn: Double(c.turn ?? 0)) } }.value
        // Le plan a pu être retouché pendant le calcul : seules les couleurs s'ajoutent.
        if let found { change(id) { $0.plan.hues = found } }
    }

    // MARK: Scans d'une même pièce

    /// Paires déjà réunies ou refusées : l'app n'en reparle plus.
    private func pair(_ a: Capture, _ b: Capture) -> String { [a.id.uuidString, b.id.uuidString].sorted().joined(separator: "+") }
    func settle(_ a: Capture, _ b: Capture) {
        let d = UserDefaults.standard
        d.set((d.stringArray(forKey: "scans.settled") ?? []).suffix(400) + [pair(a, b)], forKey: "scans.settled")
    }
    /// Un autre scan qui montre la même pièce. Cherché une fois, parmi les plus récents.
    func twin(of c: Capture) async -> Capture? {
        guard c.voxel >= 0.008, !archive.isRetouched(c.id) else { return nil }
        let past = Set(UserDefaults.standard.stringArray(forKey: "scans.settled") ?? [])
        var others: [Capture] = []
        for o in captures where others.count < 5 {
            if o.id == c.id || o.voxel < 0.008 || past.contains(pair(c, o)) || archive.isRetouched(o.id) { continue }
            others.append(o)
        }
        guard !others.isEmpty else { return nil }
        let found = await Self.search(archive, c, others)
        if !Task.isCancelled, found == nil { for o in others { settle(c, o) } }
        return found
    }
    /// Hors de l'écran, et arrêtée avec lui. À part : réunies, ces deux fonctions font planter le compilateur (Swift 6.3).
    @concurrent private nonisolated static func search(_ archive: SurveyArchive, _ c: Capture, _ others: [Capture]) async -> Capture? {
        do { return try archive.twin(of: c, among: others)?.other } catch { return nil }
    }
    func deleteCapture(_ id: UUID) { services.attempt { try archive.deleteCapture(id); captures.removeAll { $0.id == id } } }

    // MARK: Mesures

    func keep(_ m: Measure, name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        set([KeptMeasure(name: n.isEmpty ? m.kind.title : String(n.prefix(60)), measure: m)] + measures)
    }
    func deleteMeasures(_ rows: IndexSet) {
        var m = measures
        for i in rows.sorted(by: >) { m.remove(at: i) }
        set(m)
    }
    private func set(_ m: [KeptMeasure]) { services.attempt { try archive.save(m); measures = m } }

    func export(_ name: String, _ data: @autoclosure () throws -> Data) -> ExportFile? { services.attempt { try ExportFile(name: name, data: data()) } }
    func exportSweetHome(_ b: Building) -> ExportFile? {
        let safe = String(b.name.map { $0.isLetter || $0.isNumber || "._-".contains($0) ? $0 : "-" }), url = ExportFile.folder.appending(path: "\(safe).sh3d")
        return services.attempt { try b.writeSweetHome(to: url); return ExportFile(url: url) }
    }
    /// Modèle d'Apple, tel que RoomPlan l'a écrit.
    func exportModel(_ b: Building) -> ExportFile? { services.attempt { try ExportFile(name: "\(b.name).usdz", data: Data(contentsOf: archive.model(b.id))) } }
    /// Points du LiDAR et murs, sans aucune photo.
    func exportRecording(_ b: Building) -> ExportFile? { services.attempt { try ExportFile(name: "\(b.name).cwscan", data: archive.recording(b.id)) } }
    func report(_ text: String) { services.message = text }

    // MARK: Montre

    var status: SurveyStatus { station?.status ?? (isVisible ? .doors : .closed) }
    func open(_ s: any SurveyStation) { station = s; statusChanged() }
    func close(_ s: any SurveyStation) { if station === s { station = nil; statusChanged() } }

    /// Regroupe les changements : deux envois par seconde suffisent au poignet.
    func statusChanged() {
        guard sending == nil else { return }
        sending = Task { [weak self] in
            // Le premier état part tout de suite.
            try? await Task.sleep(for: .milliseconds(self?.sent == nil ? 0 : 400))
            guard let self else { return }
            sending = nil
            let now = status
            guard now != sent else { return }
            sent = now
            onStatus?(now)
        }
    }
    /// Répond avec l'état d'après : la montre n'affiche que ce que l'iPhone a vraiment accepté.
    func answer(_ command: SurveyCommand) -> SurveyStatus {
        if let station, station.status.commands.contains(command) { station.perform(command) }
        return status
    }
    /// Vrai si l'écran demandé s'ouvre.
    func open(_ d: Door) -> Bool { station == nil && isVisible && onOpen?(d) == true }
    func note(_ n: SurveyNote) -> Bool { station?.note(n.text) ?? false }
}

/// Altitude relative donnée par le baromètre de l'iPhone. Facultative : sans elle, seul l'écart d'étage du scan est affiché.
final class PhoneBarometer {
    private(set) var altitude: Double?
    private let altimeter = CMAltimeter()

    func start() {
        guard CMAltimeter.isRelativeAltitudeAvailable() else { return }
        altimeter.startRelativeAltitudeUpdates(to: .main) { @Sendable [weak self] data, _ in
            guard let a = data?.relativeAltitude.doubleValue else { return }
            Task { @MainActor in self?.altitude = a }
        }
    }
    func stop() { altimeter.stopRelativeAltitudeUpdates(); altitude = nil }
}
