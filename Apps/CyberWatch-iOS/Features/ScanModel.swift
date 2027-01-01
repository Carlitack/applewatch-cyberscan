import ARKit
import AVFoundation
import CyberCore
import Foundation
import simd
import Survey
import UIKit
import WatchBridge
// RoomPlan n'existe pas sur simulateur : l'écran y annonce qu'il faut un iPhone avec LiDAR.
#if canImport(RoomPlan) && !targetEnvironment(simulator)
import RoomPlan
#endif

/// Scan d'un bâtiment, une pièce après l'autre, dans un même repère : c'est ce qui permet de les assembler.
@Observable
final class ScanModel: SurveyStation {
    enum Phase: Equatable { case ready, scanning, working(String) }
    struct Counts: Equatable { var walls = 0, doors = 0, windows = 0, items = 0 }

    private(set) var phase = Phase.ready { didSet { if phase != oldValue { survey.statusChanged() } } }
    private(set) var counts = Counts() { didSet { if counts != oldValue { survey.statusChanged() } } }
    /// Pièces déjà relevées. Le plan est gardé après chacune : rien n'est perdu si l'app s'arrête.
    private(set) var rooms: [RoomScan] = []
    private(set) var advice: ScanAdvice?
    private(set) var problem: String?
    /// Plan terminé, à ouvrir.
    private(set) var finished: UUID?
    private(set) var startedAt: Date?
    let survey: SurveyModel
    @ObservationIgnored private var building: UUID?
    @ObservationIgnored private var isDiscarding = false
    @ObservationIgnored private var hint: ScanAdvice?
    /// Notes dictées pendant le scan, à l'endroit visé dans le repère d'ARKit.
    private struct Seen { let id = UUID(), date = Date(), text: String, place: V3 }
    @ObservationIgnored private var seen: [Seen] = []
    @ObservationIgnored private var marked: V3?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private let barometer = PhoneBarometer()
    @ObservationIgnored private var altitude: Double?
    /// Points du LiDAR de tout le bâtiment : ils servent à remesurer chaque mur.
    @ObservationIgnored private var recorder = Recorder()
    @ObservationIgnored private var wrist: WristPlan?
    @ObservationIgnored private var drawnAt = Date.distantPast
    /// Heure de la dernière image avant la pièce en cours, à l'horloge d'ARKit.
    @ObservationIgnored private var before = -Double.infinity

    init(_ s: SurveyModel) {
        survey = s
        #if DEBUG
        if s.isTesting { demonstrate() }
        #endif
    }

    // MARK: Montre

    var status: SurveyStatus {
        let done = rooms.isEmpty ? "Aucune pièce relevée" : "\(rooms.count) pièce\(rooms.count > 1 ? "s" : "") relevée\(rooms.count > 1 ? "s" : "")"
        return switch phase {
        case .ready: SurveyStatus(stage: .ready, title: "Pièce \(rooms.count + 1)", detail: problem ?? done, commands: Self.isSupported ? [.startRoom] + (rooms.isEmpty ? [] : [.finishBuilding]) : [])
        case .scanning: SurveyStatus(stage: .scanning, title: "Pièce \(rooms.count + 1)", detail: summary, advice: advice?.text, isUrgent: advice?.isUrgent ?? false, commands: [.finishRoom, .mark], cue: advice?.cue, isMarked: marked != nil, notes: seen.count, chart: chart)
        case .working(let what): SurveyStatus(stage: .working, title: what, detail: done)
        }
    }
    func perform(_ c: SurveyCommand) {
        switch c {
        case .startRoom: Task { await startRoom() }
        case .finishRoom: finishRoom()
        case .finishBuilding: Task { await finishBuilding() }
        case .mark: marked = look()
        default: break
        }
    }
    var summary: String {
        func n(_ v: Int, _ one: String) -> String { "\(v) \(one)\(v > 1 ? "s" : "")" }
        return [n(counts.walls, "mur"), n(counts.doors, "porte"), n(counts.windows, "fenêtre")].joined(separator: ", ")
    }

    // MARK: Écran

    func appear() {
        survey.open(self)
        guard Self.isSupported else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        barometer.start()
    }
    func disappear() {
        ticker?.cancel(); ticker = nil
        isDiscarding = true
        survey.finder.stop()
        stopCapture()
        barometer.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        survey.close(self)
    }

    // MARK: Notes

    func note(_ text: String) -> Bool {
        guard phase != .ready || !rooms.isEmpty, let p = marked ?? look() else { return false }
        marked = nil
        seen.append(Seen(text: text, place: p))
        pinNotes()
        survey.statusChanged()
        return true
    }
    /// Pose les notes sur le plan. Refait à chaque pièce : le plan se recalcule, et elles le suivent. Avant la première, elles attendent.
    private func pinNotes() {
        guard !seen.isEmpty, let building, let plan = survey.building(building)?.plan else { return }
        let own = Set(seen.map(\.id))
        let fresh = seen.compactMap { s -> Pin? in
            guard var p = plan.pinned(seen: s.place) else { return nil }
            p.id = s.id; p.note = s.text; p.date = s.date
            return p
        }
        do { try survey.archive.save(survey.archive.pins(on: .plan(building)).filter { !own.contains($0.id) } + fresh, on: .plan(building)) }
        catch { survey.report("Le plan est gardé, mais pas ses notes : \(error.localizedDescription)") }
    }

    private func setAdvice(_ a: ScanAdvice?) {
        guard a != advice else { return }
        advice = a
        survey.statusChanged()
    }
    private func keep(_ plan: FloorPlan) {
        if let building, survey.building(building) != nil { survey.change(building) { $0.plan = plan } }
        else {
            let b = Building(name: "Bâtiment du \(Date().formatted(.dateTime.day().month().hour().minute()))", plan: plan)
            building = b.id
            survey.store(b)
        }
        pinNotes()
    }

    #if DEBUG
    private(set) var isDemonstration = false
    func demonstrate() {
        isDemonstration = true
        phase = .scanning
        counts = Counts(walls: 4, doors: 1, windows: 2, items: 3)
        advice = ScanAdvice("Ralentissez", isUrgent: true, .slow)
        startedAt = Date()
    }
    #else
    let isDemonstration = false
    #endif

    #if canImport(RoomPlan) && !targetEnvironment(simulator)
    static var isSupported: Bool { RoomCaptureSession.isSupported }

    // MARK: Capture

    @ObservationIgnored private let ar = ARSession()
    @ObservationIgnored private(set) lazy var view = RoomCaptureView(frame: .zero, arSession: ar)
    @ObservationIgnored private var captured: [CapturedRoom] = []
    @ObservationIgnored private var proxy: CaptureProxy?

    func startRoom() async {
        guard phase == .ready else { return }
        problem = nil
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            problem = "Caméra refusée. Réglages › CYBER WATCH › Appareil photo."
            survey.statusChanged()
            return
        }
        guard phase == .ready else { return }
        if proxy == nil {
            let p = CaptureProxy { [weak self] e in Task { @MainActor in self?.receive(e) } }
            proxy = p
            view.captureSession.delegate = p
        }
        isDiscarding = false
        hint = nil
        counts = Counts()
        altitude = barometer.altitude
        startedAt = Date()
        before = recorder.frames.last?.time ?? -.infinity
        if rooms.isEmpty { survey.finder.begin() }
        wrist = WristPlan(rooms)
        survey.finder.start()
        phase = .scanning
        view.captureSession.run(configuration: RoomCaptureSession.Configuration())
        ticker = Task { [weak self] in
            var turn = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                self?.record()
                turn += 1
                if turn % 3 == 0 { self?.watchOver() }
            }
        }
    }
    func finishRoom() {
        guard phase == .scanning else { return }
        ticker?.cancel(); ticker = nil
        setAdvice(nil)
        phase = .working("Mise en plan")
        survey.finder.stop()
        view.captureSession.stop(pauseARSession: false)
        // RoomPlan rend toujours son relevé, en principe : ne pas rester bloqué s'il ne le fait pas.
        let room = rooms.count, start = startedAt
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(60))
            guard let self, phase == .working("Mise en plan"), rooms.count == room, startedAt == start else { return }
            problem = "Le scan n'a rien rendu. Recommencez cette pièce."
            phase = .ready
        }
    }
    /// Oublie la pièce en cours, pas les précédentes.
    func restartRoom() {
        guard phase == .scanning else { return }
        isDiscarding = true
        finishRoom()
    }
    private func stopCapture() {
        view.captureSession.stop(pauseARSession: true)
        ar.pause()
    }

    /// Garde cinq images de profondeur par seconde, quand le repérage est sûr. RoomPlan règle lui-même la caméra :
    /// s'il ne demande pas la profondeur, rien n'est gardé, et le plan dit que ses murs n'ont pas été remesurés.
    private func record() {
        guard phase == .scanning, let f = ar.currentFrame, case .normal = f.camera.trackingState else { return }
        survey.finder.look(Pose(f.camera.transform), at: f.timestamp)
        guard recorder.wants(f.timestamp), let k = Keyframe(f) else { return }
        recorder.add(k)
    }
    /// Remesure les murs à partir des points, hors de l'écran : quelques secondes pour un grand logement.
    private func measured(_ scans: [RoomScan]) async -> FloorPlan {
        let r = Recording(scans: scans, frames: recorder.frames), bias = survey.phoneBias, place = survey.finder.place
        return await Task.detached(priority: .userInitiated) { r.plan(bias: bias, place: place) }.value
    }

    /// Ce que RoomPlan ne signale pas : repérage perdu, scan trop long, iPhone trop chaud.
    private func watchOver() {
        guard phase == .scanning else { return }
        // La flèche de la montre suit l'iPhone.
        survey.statusChanged()
        if case .limited(let reason)? = ar.currentFrame?.camera.trackingState, reason != .initializing {
            setAdvice(reason == .excessiveMotion ? ScanAdvice("Ralentissez", isUrgent: true, .slow) : ScanAdvice("Repérage perdu : revenez vers une zone déjà vue", isUrgent: true, .lost))
        } else if let hint { setAdvice(hint) }
        else if [.serious, .critical].contains(ProcessInfo.processInfo.thermalState) { setAdvice(ScanAdvice("L'iPhone chauffe : terminez cette pièce", isUrgent: true, .limit)) }
        else if let startedAt, startedAt.timeIntervalSinceNow < -300 { setAdvice(ScanAdvice("Plus de 5 minutes : terminez cette pièce", isUrgent: true, .limit)) }
        else { setAdvice(nil) }
    }

    private func receive(_ e: CaptureProxy.Event) {
        switch e {
        case .update(let r):
            guard phase == .scanning else { return }
            counts = Counts(walls: r.walls.count, doors: r.doors.count, windows: r.windows.count, items: r.objects.count)
            if drawnAt.timeIntervalSinceNow < -0.8 { drawnAt = Date(); wrist = WristPlan(rooms + [r.scan(altitude: nil)]) }
        case .instruction(let a): hint = a
        case .ended(let data, let error): Task { await ended(data, error) }
        }
    }

    private func ended(_ data: CapturedRoomData, _ error: (any Error)?) async {
        ticker?.cancel(); ticker = nil
        setAdvice(nil)
        guard !isDiscarding else { recorder.forget(after: before); phase = .ready; return }
        phase = .working("Mise en plan")
        do {
            let room = try await Self.build(data)
            guard !room.walls.isEmpty else { throw CyberError.unavailable("Aucun mur trouvé. Recommencez en visant les murs, du sol au plafond.") }
            captured.append(room)
            rooms.append(room.scan(altitude: altitude))
            problem = error.map(Self.explain)
            // Gardé tout de suite, puis remplacé par le plan remesuré.
            keep(FloorPlan(scans: rooms, place: survey.finder.place))
            phase = .working("Mesure des murs")
            keep(await measured(rooms))
        } catch let failure { recorder.forget(after: before); problem = Self.explain(error ?? failure) }
        phase = .ready
    }
    private nonisolated static func build(_ d: CapturedRoomData) async throws -> CapturedRoom { try await RoomBuilder(options: [.beautifyObjects]).capturedRoom(from: d) }
    private nonisolated static func assemble(_ r: [CapturedRoom]) async throws -> CapturedStructure { try await StructureBuilder(options: [.beautifyObjects]).capturedStructure(from: r) }

    /// Assemble les pièces. Si Apple refuse l'assemblage, le plan pièce par pièce, déjà gardé, reste valable : même repère.
    func finishBuilding() async {
        guard phase == .ready, let building, !captured.isEmpty else { return }
        phase = .working("Assemblage du bâtiment")
        ar.pause()
        let model = survey.archive.model(building)
        var scans = rooms
        do {
            if captured.count == 1 { try captured[0].export(to: model) }
            else {
                let s = try await Self.assemble(captured)
                // Altitudes relevées pièce par pièce : à rattacher aux pièces assemblées.
                let known = Dictionary(zip(captured.map(\.identifier), rooms.map(\.altitude)), uniquingKeysWith: { a, _ in a })
                let joined = s.rooms.enumerated().map { i, r in r.scan(altitude: known[r.identifier] ?? (s.rooms.count == rooms.count ? rooms[i].altitude : nil)) }
                if joined.count == rooms.count { scans = joined; keep(await measured(joined)) }
                try s.export(to: model)
            }
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: model.path)
        } catch { survey.report("Le plan est gardé, mais sans le modèle 3D d'Apple : \(Self.explain(error))") }
        await saveRecording(scans, of: building)
        phase = .ready
        finished = building
    }

    /// Le relevé brut permet de refaire le calcul plus tard. Son absence n'empêche rien.
    private func saveRecording(_ scans: [RoomScan], of building: UUID) async {
        guard !recorder.frames.isEmpty else { return }
        let r = Recording(scans: scans, frames: recorder.frames), archive = survey.archive
        do { try await Task.detached(priority: .userInitiated) { try archive.save(r, for: building) }.value }
        catch { survey.report("Le plan est gardé, mais pas le relevé brut : \(error.localizedDescription)") }
    }

    private static func explain(_ e: any Error) -> String {
        guard let c = e as? RoomCaptureSession.CaptureError else { return e.localizedDescription }
        return switch c {
        case .exceedSceneSizeLimit: "Zone trop grande pour un seul scan : terminez ce plan, puis commencez-en un autre."
        case .worldTrackingFailure: "Repérage perdu. Recommencez cette pièce, plus lentement."
        case .deviceTooHot: "L'iPhone est trop chaud. Laissez-le refroidir quelques minutes."
        case .deviceNotSupported: "Cet iPhone n'a pas de LiDAR."
        default: c.localizedDescription
        }
    }
    /// Endroit visé au centre de l'image, dans le repère d'ARKit.
    /// Le plan pour la montre : les pièces finies, puis celle en cours.
    private var chart: SurveyChart? {
        guard let wrist, let t = ar.currentFrame?.camera.transform else { return nil }
        let p = Pose(t)
        return wrist.chart(eye: V2(p.center.x, p.center.z), aim: atan2(-p.z.x, p.z.z), share: nil)
    }
    private func look() -> V3? { phase == .scanning ? ar.currentFrame.flatMap(MeterModel.aimed) : nil }
    #else
    private var chart: SurveyChart? { nil }
    static let isSupported = false
    private func look() -> V3? { isDemonstration ? V3(1, 1, 1) : nil }
    func startRoom() async {}
    func finishRoom() {}
    func restartRoom() {}
    func finishBuilding() async {}
    private func stopCapture() {}
    #endif
}

extension Pose {
    nonisolated init(_ m: simd_float4x4) {
        func v(_ c: SIMD4<Float>) -> V3 { V3(Double(c.x), Double(c.y), Double(c.z)) }
        self.init(x: v(m.columns.0), y: v(m.columns.1), z: v(m.columns.2), center: v(m.columns.3))
    }
}

#if canImport(RoomPlan) && !targetEnvironment(simulator)
/// Les rappels arrivent sur une file de RoomPlan. Tout ce qui est transmis est une copie.
private nonisolated final class CaptureProxy: RoomCaptureSessionDelegate, @unchecked Sendable {
    nonisolated enum Event: Sendable { case update(CapturedRoom), instruction(ScanAdvice?), ended(CapturedRoomData, (any Error)?) }
    private let send: @Sendable (Event) -> Void
    init(_ send: @escaping @Sendable (Event) -> Void) { self.send = send }
    private static func advice(_ i: RoomCaptureSession.Instruction) -> ScanAdvice? {
        switch i {
        case .normal: nil
        case .moveCloseToWall: ScanAdvice("Approchez-vous du mur", .far)
        case .moveAwayFromWall: ScanAdvice("Éloignez-vous du mur", .close)
        case .turnOnLight: ScanAdvice("Trop sombre : allumez la lumière", isUrgent: true)
        case .slowDown: ScanAdvice("Ralentissez", isUrgent: true, .slow)
        case .lowTexture: ScanAdvice("Surface trop unie : visez un coin ou un meuble")
        @unknown default: nil
        }
    }
    func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) { send(.update(room)) }
    func captureSession(_ session: RoomCaptureSession, didProvide instruction: RoomCaptureSession.Instruction) {
        send(.instruction(Self.advice(instruction)))
    }
    func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: (any Error)?) { send(.ended(data, error)) }
}

nonisolated extension CapturedRoom {
    func scan(altitude: Double?) -> RoomScan {
        var names: [String] = []
        for s in sections { if let n = Self.name(s.label), !names.contains(n) { names.append(n) } }
        return RoomScan(id: identifier, name: names.isEmpty ? nil : names.joined(separator: " et "),
                        surfaces: walls.map { Self.surface($0, .wall) } + floors.map { Self.surface($0, .floor) } + doors.map { Self.surface($0, .opening(.door)) }
                            + windows.map { Self.surface($0, .opening(.window)) } + openings.map { Self.surface($0, .opening(.opening)) },
                        objects: objects.map { .init(kind: Self.kind($0.category), pose: Pose($0.transform), size: V3(Double($0.dimensions.x), Double($0.dimensions.y), Double($0.dimensions.z)), style: Self.style($0)) },
                        altitude: altitude)
    }
    static func surface(_ s: Surface, _ k: RoomScan.Surface.Kind) -> RoomScan.Surface {
        .init(id: s.identifier, kind: k, pose: Pose(s.transform), width: Double(s.dimensions.x), height: Double(s.dimensions.y),
              corners: s.polygonCorners.map { V3(Double($0.x), Double($0.y), Double($0.z)) }, parent: s.parentIdentifier, isSure: s.confidence != .low, isCurved: s.curve != nil)
    }
    static func name(_ l: Section.Label) -> String? {
        switch l {
        case .bathroom: "Salle de bains"; case .bedroom: "Chambre"; case .diningRoom: "Salle à manger"; case .kitchen: "Cuisine"; case .livingRoom: "Salon"
        default: nil
        }
    }
    /// Forme reconnue par Apple : elle choisit le dessin du meuble, ses dimensions restent celles du scan.
    static func style(_ o: Object) -> FloorPlan.Item.Style? {
        var found: FloorPlan.Item.Style?
        for a in o.attributes {
            if let t = a as? ChairType { if t == .stool { found = .stool } else if t == .swivel { found = .swivel } }
            if let t = a as? SofaType { if t == .lShaped || t == .lShapedExtension { found = .cornerSofa } else if t == .singleSeat { found = .singleSofa } }
            if let t = a as? StorageType { found = t == .shelf ? .shelf : .cabinet }
            if let t = a as? TableShapeType { if t == .circularElliptic { found = .roundTable } else if t == .lShaped { found = .cornerTable } }
            if let t = a as? TableType, t == .coffee, found == nil { found = .coffee }
        }
        return found
    }
    static func kind(_ c: Object.Category) -> FloorPlan.Item.Kind {
        switch c {
        case .storage: .storage; case .refrigerator: .refrigerator; case .stove: .stove; case .bed: .bed; case .sink: .sink; case .washerDryer: .washer
        case .toilet: .toilet; case .bathtub: .bathtub; case .oven: .oven; case .dishwasher: .dishwasher; case .table: .table; case .sofa: .sofa
        case .chair: .chair; case .fireplace: .fireplace; case .television: .television; case .stairs: .stairs
        @unknown default: .other
        }
    }
}
#endif
