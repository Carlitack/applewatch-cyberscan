import AVFoundation
import CyberDesign
import PhotosUI
import QuickLook
import Survey
import SwiftUI
import UIKit

/// Notes d'un plan ou d'un scan 3D, gardées avec lui.
@Observable
final class PinBoard {
    let shelf: SurveyArchive.Shelf
    private(set) var pins: [Pin] = []
    var problem: String?
    @ObservationIgnored private let archive: SurveyArchive

    init(_ a: SurveyArchive, _ s: SurveyArchive.Shelf) { archive = a; shelf = s; reload() }
    func reload() { pins = archive.pins(on: shelf) }
    func number(_ p: Pin) -> Int { (pins.firstIndex { $0.id == p.id } ?? pins.count) + 1 }
    func keep(_ p: Pin) { store(pins.contains { $0.id == p.id } ? pins.map { $0.id == p.id ? p : $0 } : pins + [p]) }
    func remove(_ p: Pin) { store(pins.filter { $0.id != p.id }) }
    /// Efface ce qu'une note abandonnée a laissé.
    func tidy() { store(pins) }
    private func store(_ p: [Pin]) { do { try archive.save(p, on: shelf); pins = p; problem = nil } catch { problem = error.localizedDescription } }

    func url(photo: UUID) -> URL { archive.attachment(photo, .photo, on: shelf) }
    func url(memo: UUID) -> URL { archive.attachment(memo, .memo, on: shelf) }
    func picture(_ id: UUID) -> UIImage? { UIImage(contentsOfFile: url(photo: id).path) }
    /// Réduit la photo, retire l'endroit et la date qu'elle porte, et cache les visages si c'est demandé dans les réglages.
    func add(_ d: Data) async -> UUID? {
        let id = UUID(), archive = archive, shelf = shelf
        do {
            try await Task.detached(priority: .userInitiated) {
                guard let small = try Pixels.shrunk(d, hidingFaces: Faces.isOn) else { throw Dresser.Unreadable() }
                try archive.save(photo: small, id, on: shelf)
            }.value
            return id
        } catch { problem = "Cette photo n'a pas pu être ajoutée : \(error.localizedDescription)."; return nil }
    }
}

/// Mémos vocaux : un seul enregistrement ou une seule écoute à la fois.
@Observable
final class VoiceNotes {
    private(set) var recording: UUID?
    private(set) var playing: UUID?
    private(set) var seconds = 0.0
    private(set) var problem: String?
    static let most = 600.0
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var player: AVAudioPlayer?
    @ObservationIgnored private var watch: Task<Void, Never>?

    func start(_ id: UUID, at url: URL) async {
        stopPlaying()
        problem = nil
        guard await AVAudioApplication.requestRecordPermission() else { problem = "Le micro est refusé. Autorisez-le dans Réglages › Apps › CYBER WATCH."; return }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .spokenAudio, options: [.defaultToSpeaker])
            try s.setActive(true)
            let r = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue])
            guard r.record(forDuration: Self.most) else { problem = "L'enregistrement n'a pas démarré."; return }
            recorder = r; recording = id; seconds = 0
            watch = Task { [weak self] in
                while !Task.isCancelled, let self, let r = self.recorder, r.isRecording { self.seconds = r.currentTime; try? await Task.sleep(for: .milliseconds(200)) }
            }
        } catch { problem = "L'enregistrement n'a pas démarré : \(error.localizedDescription)." }
    }
    /// Durée enregistrée. Vide si rien n'a été gardé.
    func stop() -> Pin.Memo? {
        guard let r = recorder, let id = recording else { return nil }
        watch?.cancel()
        // Une fois arrêté, le temps retombe à zéro.
        let t = r.isRecording ? r.currentTime : seconds
        r.stop()
        recorder = nil; recording = nil
        rest()
        return t > 0.5 ? Pin.Memo(id: id, seconds: t) : nil
    }
    func play(_ id: UUID, at url: URL) {
        if playing == id { return stopPlaying() }
        stopPlaying()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            guard p.play() else { return }
            player = p; playing = id; problem = nil
            watch = Task { [weak self] in
                while !Task.isCancelled, let self, self.player?.isPlaying == true { try? await Task.sleep(for: .milliseconds(200)) }
                if !Task.isCancelled { self?.stopPlaying() }
            }
        } catch { problem = "Ce mémo est illisible." }
    }
    func stopPlaying() { guard player != nil else { return }; watch?.cancel(); player?.stop(); player = nil; playing = nil; rest() }
    /// Rend le son aux autres apps.
    private func rest() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
}

private struct CameraPicker: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss
    let take: (Data) -> Void
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(take: take, close: { dismiss() }) }
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let take: (Data) -> Void, close: () -> Void
        init(take: @escaping (Data) -> Void, close: @escaping () -> Void) { self.take = take; self.close = close }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let d = (info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.95) { take(d) }
            close()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { close() }
    }
}

struct PinEditor: View {
    @Environment(\.dismiss) private var dismiss
    let board: PinBoard
    @State var pin: Pin
    @State private var voice = VoiceNotes()
    @State private var chosen: [PhotosPickerItem] = []
    @State private var isShooting = false
    @State private var isAdding = false
    @State private var isDeleting = false
    @State private var preview: URL?
    private var isNew: Bool { !board.pins.contains { $0.id == pin.id } }

    var body: some View {
        Form {
            Section {
                TextField("Titre, par exemple Fuite sous l'évier", text: $pin.title)
                TextField("Note", text: $pin.note, axis: .vertical).lineLimit(3...12)
            }.cyberRow()
            Section("Photos") {
                if !pin.photos.isEmpty {
                    ScrollView(.horizontal) { HStack(spacing: 10) { ForEach(pin.photos, id: \.self) { thumbnail($0) } } }.scrollIndicators(.hidden)
                }
                if CameraPicker.isAvailable { Button("Prendre une photo", systemImage: "camera") { isShooting = true } }
                PhotosPicker(selection: $chosen, maxSelectionCount: 10, matching: .images) { Label("Choisir dans mes photos", systemImage: "photo.on.rectangle") }
                if isAdding { HStack { ProgressView(); Text("Ajout…").foregroundStyle(CW.secondary) } }
            }.cyberRow()
            Section("Mémos vocaux") {
                ForEach(pin.memos) { m in
                    HStack {
                        Button { voice.play(m.id, at: board.url(memo: m.id)) } label: { Label(m.date.formatted(date: .abbreviated, time: .shortened), systemImage: voice.playing == m.id ? "stop.circle.fill" : "play.circle.fill") }
                        Spacer()
                        Text(Duration.seconds(m.seconds), format: .time(pattern: .minuteSecond)).monospacedDigit().foregroundStyle(CW.secondary)
                        Button("Effacer ce mémo", systemImage: "trash", role: .destructive) { voice.stopPlaying(); pin.memos.removeAll { $0.id == m.id } }.labelStyle(.iconOnly)
                    }.buttonStyle(.borderless)
                }
                if voice.recording != nil {
                    HStack {
                        Label { Text(Duration.seconds(voice.seconds), format: .time(pattern: .minuteSecond)).monospacedDigit() } icon: { Image(systemName: "waveform").foregroundStyle(CW.red) }
                        Spacer()
                        Button("Arrêter", action: endMemo).buttonStyle(.borderedProminent).foregroundStyle(.black)
                    }
                } else {
                    Button("Enregistrer un mémo", systemImage: "mic") { let id = UUID(); Task { await voice.start(id, at: board.url(memo: id)) } }
                }
                if let p = voice.problem { Text(p).font(.caption).foregroundStyle(CW.orange) }
            }.cyberRow()
            if let p = board.problem { Text(p).font(.callout).foregroundStyle(CW.orange).cyberRow() }
            if !isNew { Section { Button("Supprimer cette note", systemImage: "trash", role: .destructive) { isDeleting = true } }.cyberRow() }
        }
        .navigationTitle(isNew ? "Nouvelle note" : "Note \(board.number(pin))").navigationBarTitleDisplayMode(.inline).cyberScreen()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Fermer") { _ = voice.stop(); voice.stopPlaying(); board.tidy(); dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Garder", action: keep).disabled(isAdding || isEmpty) }
        }
        .interactiveDismissDisabled()
        .onChange(of: chosen) { take() }
        .fullScreenCover(isPresented: $isShooting) { CameraPicker { d in Task { await add([d]) } }.ignoresSafeArea() }
        .quickLookPreview($preview)
        .confirmationDialog("Supprimer cette note, ses photos et ses mémos ?", isPresented: $isDeleting, titleVisibility: .visible) { Button("Supprimer", role: .destructive) { voice.stopPlaying(); board.remove(pin); dismiss() } }
        .onDisappear { _ = voice.stop(); voice.stopPlaying() }
    }
    private var isEmpty: Bool { voice.recording == nil && pin.photos.isEmpty && pin.memos.isEmpty && (pin.title + pin.note).allSatisfy(\.isWhitespace) }
    private func thumbnail(_ id: UUID) -> some View {
        Button { preview = board.url(photo: id) } label: {
            Group { if let i = board.picture(id) { Image(uiImage: i).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(CW.secondary) } }
                .frame(width: 96, height: 96).background(CW.background).clipShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain).accessibilityLabel("Photo \((pin.photos.firstIndex(of: id) ?? 0) + 1)")
        .overlay(alignment: .topTrailing) {
            Button("Retirer cette photo", systemImage: "xmark.circle.fill") { pin.photos.removeAll { $0 == id } }.labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.white, .black.opacity(0.7)).padding(5)
        }
    }
    private func endMemo() { if let m = voice.stop() { pin.memos.append(m) } }
    private func take() {
        let items = chosen
        guard !items.isEmpty else { return }
        chosen = []
        isAdding = true
        Task {
            var d: [Data] = []
            for i in items { if let x = try? await i.loadTransferable(type: Data.self) { d.append(x) } }
            await add(d)
        }
    }
    private func add(_ d: [Data]) async {
        isAdding = true
        for x in d { if let id = await board.add(x) { pin.photos.append(id) } }
        isAdding = false
    }
    private func keep() {
        endMemo(); voice.stopPlaying()
        pin.title = String(pin.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        board.keep(pin)
        if board.problem == nil { dismiss() }
    }
}

struct PinRow: View {
    let board: PinBoard, pin: Pin
    var place: String?
    var body: some View {
        HStack(spacing: 12) {
            Text("\(board.number(pin))").font(.caption.bold().monospacedDigit()).foregroundStyle(.black).frame(width: 26, height: 26).background(CW.orange, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(pin.name(board.number(pin))).foregroundStyle(.white).lineLimit(2)
                HStack(spacing: 8) {
                    if let place { Text(place) }
                    Text(pin.date.formatted(date: .abbreviated, time: .omitted))
                    if !pin.photos.isEmpty { Label("\(pin.photos.count)", systemImage: "photo").accessibilityLabel("\(pin.photos.count) photos") }
                    if !pin.memos.isEmpty { Label("\(pin.memos.count)", systemImage: "waveform").accessibilityLabel("\(pin.memos.count) mémos vocaux") }
                }.font(.caption).foregroundStyle(CW.secondary)
            }
            Spacer(minLength: 0)
            if let f = pin.photos.first, let i = board.picture(f) { Image(uiImage: i).resizable().scaledToFill().frame(width: 44, height: 44).clipShape(.rect(cornerRadius: 8)).accessibilityHidden(true) }
        }
    }
}

/// Plan avec ses notes : toucher le plan en épingle une, toucher un numéro l'ouvre.
struct PlanNotesView: View {
    @Environment(AppModel.self) private var app
    let building: UUID
    @State var storey: Int
    @State private var board: PinBoard?
    @State private var edited: Pin?
    var body: some View {
        Group { if let p = app.survey.building(building)?.plan, let board { content(p, board) } else { ProgressView() } }
            .navigationTitle("Notes et photos").navigationBarTitleDisplayMode(.inline).cyberScreen()
            .onAppear { if board == nil { board = PinBoard(app.survey.archive, .plan(building)) } }
    }
    private func content(_ p: FloorPlan, _ board: PinBoard) -> some View {
        List {
            Section {
                if p.storeys.count > 1 { Picker("Niveau", selection: $storey) { ForEach(p.storeys, id: \.self) { Text("Niveau \($0 + 1)").tag($0) } }.pickerStyle(.segmented).listRowSeparator(.hidden) }
                GeometryReader { g in
                    PlanCanvas(plan: p, storey: storey, pins: board.pins).contentShape(.rect)
                        .gesture(SpatialTapGesture().onEnded { touch($0.location, p, board, g.size) })
                }.frame(height: 360).listRowSeparator(.hidden)
            } footer: { Text("Touchez le plan pour épingler une note, une photo ou un mémo vocal.") }.cyberRow()
            if !board.pins.isEmpty {
                Section("Notes") { ForEach(board.pins) { n in Button { edited = n } label: { PinRow(board: board, pin: n, place: p.room(of: n)?.name) } } }.cyberRow()
            }
        }
        .sheet(item: $edited) { n in NavigationStack { PinEditor(board: board, pin: n) } }
    }
    private func touch(_ q: CGPoint, _ p: FloorPlan, _ board: PinBoard, _ size: CGSize) {
        // Le même cadrage que le dessin.
        let area = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10), k = PlanDrawing.fit(p, storey, in: area.size), b = p.bounds(storey: storey), middle = (b.min + b.max) / 2
        let at = middle + V2(Double((q.x - area.midX) / k), Double((q.y - area.midY) / k)), reach = Double(22 / k)
        let near = board.pins.filter { $0.storey == storey }.map { n -> (Pin, Double) in let d = p.spot(of: n) - at; return (n, (d * d).sum().squareRoot()) }.min { $0.1 < $1.1 }
        edited = near.flatMap { $0.1 < reach ? $0.0 : nil } ?? p.pinned(at: at, storey: storey)
    }
}

/// Liste des notes d'un scan 3D.
struct ScanNotesView: View {
    @Environment(\.dismiss) private var dismiss
    let board: PinBoard, add: () -> Void, open: (Pin) -> Void
    var body: some View {
        List {
            Section { Button("Épingler une note", systemImage: "mappin.and.ellipse") { dismiss(); add() } } footer: { Text("Puis touchez l'endroit dans le scan. Une note peut contenir du texte, des photos et des mémos vocaux.") }.cyberRow()
            if !board.pins.isEmpty { Section("Notes") { ForEach(board.pins) { n in Button { dismiss(); open(n) } label: { PinRow(board: board, pin: n) } } }.cyberRow() }
        }
        .navigationTitle("Notes et photos").navigationBarTitleDisplayMode(.inline).cyberScreen()
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
    }
}
