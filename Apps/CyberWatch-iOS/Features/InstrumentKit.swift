import AVFoundation
import CyberDesign
import SensorKit
import Survey
import SwiftUI
import UIKit

// Ce que les instruments ont en commun : mesures gardées, courbe, partage, caméra.

/// Mesures gardées, sur cet iPhone seulement.
@Observable
final class Journal {
    static let shared = Journal()
    private(set) var records: [InstrumentRecord]
    private static var file: URL { URL.applicationSupportDirectory.appending(path: "mesures.json") }
    private init() { records = (try? JSONDecoder().decode([InstrumentRecord].self, from: Data(contentsOf: Self.file))) ?? [] }
    func add(_ r: InstrumentRecord) { records.insert(r, at: 0); save() }
    func remove(_ o: IndexSet) { records.remove(atOffsets: o); save() }
    private func save() {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(records).write(to: Self.file, options: [.atomic, .completeFileProtection])
    }
}

/// Courbe qui défile. `floor` : hauteur minimale de l'échelle, pour ne pas grossir le bruit.
struct Trace: View {
    let values: [Double]
    var low = 0.0, floor = 1.0, mark: Double?, label = "Courbe"
    var body: some View {
        Canvas { g, size in
            let top = max(low + floor, values.max() ?? 0), bottom = min(low, values.min() ?? low), span = max(1e-9, top - bottom)
            func y(_ v: Double) -> Double { size.height - 4 - (v - bottom) / span * (size.height - 8) }
            for k in 0...2 { let h = 4 + (size.height - 8) * Double(k) / 2; g.stroke(Path { $0.move(to: CGPoint(x: 0, y: h)); $0.addLine(to: CGPoint(x: size.width, y: h)) }, with: .color(CW.stroke), lineWidth: 0.5) }
            if let mark, mark < top { g.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(mark))); $0.addLine(to: CGPoint(x: size.width, y: y(mark))) }, with: .color(CW.orange), style: StrokeStyle(lineWidth: 1, dash: [4, 4])) }
            guard values.count > 1 else { return }
            // Un point par pixel au plus : le maximum de chaque tranche, pour ne perdre aucun pic.
            let step = max(1, values.count / max(1, Int(size.width)))
            let p = Path { p in
                for (k, i) in stride(from: 0, to: values.count, by: step).enumerated() {
                    let v = values[i..<min(values.count, i + step)].max() ?? 0, q = CGPoint(x: size.width * Double(i) / Double(values.count - 1), y: y(v))
                    if k == 0 { p.move(to: q) } else { p.addLine(to: q) }
                }
            }
            g.stroke(p, with: .color(CW.tint), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
        .frame(height: 140).accessibilityElement().accessibilityLabel(label)
    }
}

/// Grande valeur, et ce qu'elle veut dire.
struct Reading: View {
    let value: String, detail: String
    var color = CW.ink
    var body: some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 56, weight: .bold, design: .rounded).monospacedDigit()).foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.5)
            Text(detail).font(.subheadline).foregroundStyle(CW.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }
}
extension View {
    func card() -> some View { padding().frame(maxWidth: .infinity, alignment: .leading).background(CW.surface, in: .rect(cornerRadius: 18)) }
}
struct InstrumentPage<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        ScrollView { VStack(spacing: 16) { content() }.padding() }.background(CW.background).navigationTitle(title).navigationBarTitleDisplayMode(.inline)
    }
}
struct Note: View {
    let text: String
    init(_ t: String) { text = t }
    var body: some View { Text(text).font(.footnote).foregroundStyle(CW.secondary).frame(maxWidth: .infinity, alignment: .leading) }
}

/// Garder la mesure, ou la partager en image ou en tableau.
struct KeepBar: View {
    let isReady: Bool, record: () -> InstrumentRecord
    @State private var kept = 0
    var body: some View {
        HStack(spacing: 12) {
            Button { Journal.shared.add(record()); kept += 1 } label: { Label(kept == 0 ? "Garder" : "Gardée", systemImage: kept == 0 ? "tray.and.arrow.down" : "checkmark").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                .sensoryFeedback(.success, trigger: kept)
            ShareRecord(record: record)
        }.controlSize(.large).disabled(!isReady)
            .task(id: kept) { guard kept > 0 else { return }; try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { kept = 0 } }
    }
}
struct ShareRecord: View {
    let record: () -> InstrumentRecord
    @State private var file: ExportFile?
    @State private var problem: String?
    var body: some View {
        Menu {
            Button("Image", systemImage: "photo") { share { r in RecordCard.png(r).map { ("\(r.tool).png", $0) } } }
            Button("Tableau (CSV)", systemImage: "tablecells") { share { ("\($0.tool).csv", Data($0.csv.utf8)) } }
        } label: { Label("Partager", systemImage: "square.and.arrow.up") }.buttonStyle(.bordered)
            .sheet(item: $file) { ShareSheet(file: $0) }
            .alert("Partage impossible", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("OK") {} } message: { Text(problem ?? "") }
    }
    private func share(_ make: (InstrumentRecord) -> (String, Data)?) {
        guard let (name, data) = make(record()) else { problem = "L'image n'a pas pu être dessinée."; return }
        do { file = try ExportFile(name: name, data: data) } catch { problem = error.localizedDescription }
    }
}
/// La mesure en image, toujours sur fond clair.
struct RecordCard: View {
    let record: InstrumentRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(record.tool).font(.title3.bold()); Text(record.value).font(.system(size: 44, weight: .bold, design: .rounded))
            ForEach(Array(record.details.enumerated()), id: \.offset) { Text($0.element).font(.callout).foregroundStyle(.secondary) }
            if record.columns.count > 1, record.rows.count > 1 {
                let v = record.rows.compactMap { $0.count > 1 && $0[1].isFinite ? $0[1] : nil }
                Trace(values: v, low: v.min() ?? 0); Text(record.columns[1]).font(.caption).foregroundStyle(.secondary)
            }
            Text("\(record.date.formatted(date: .long, time: .shortened)) · CYBER WATCH").font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(width: 420, alignment: .leading).background(.white).environment(\.colorScheme, .light)
    }
    static func png(_ r: InstrumentRecord) -> Data? {
        let i = ImageRenderer(content: RecordCard(record: r)); i.scale = 3
        return i.uiImage?.pngData()
    }
}
struct JournalView: View {
    private let journal = Journal.shared
    var body: some View {
        List {
            ForEach(journal.records) { r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.value).font(.headline); Text(r.tool).font(.subheadline)
                        Text(r.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(CW.secondary)
                    }
                    Spacer()
                    ShareRecord { r }.labelStyle(.iconOnly)
                }.cyberRow()
            }.onDelete { journal.remove($0) }
        }
        .overlay { if journal.records.isEmpty { ContentUnavailableView("Aucune mesure gardée", systemImage: "tray", description: Text("Dans un outil, touchez « Garder ».")) } }
        .navigationTitle("Mesures gardées").navigationBarTitleDisplayMode(.inline).cyberScreen()
    }
}

// MARK: Caméra

/// Caméra arrière, réglée et lancée hors du fil principal : la démarrer bloque.
nonisolated final class CameraFeed: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput(), queue = DispatchQueue(label: "cyberwatch.camera", qos: .userInitiated), lock = NSLock()
    private var waiting: CheckedContinuation<Data?, Never>?
    /// Réglée une fois ; touchée sur `queue` seulement.
    private var angle: Double?

    /// Angle de champ du grand côté de l'image, en degrés. Nil si la caméra est refusée ou absente.
    func open() async -> Double? {
        guard await AVCaptureDevice.requestAccess(for: .video) else { return nil }
        return await withCheckedContinuation { c in queue.async { c.resume(returning: self.begin()) } }
    }
    private func begin() -> Double? {
        if angle == nil {
            guard let d = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back), let i = try? AVCaptureDeviceInput(device: d) else { return nil }
            session.beginConfiguration()
            session.sessionPreset = .photo
            guard session.canAddInput(i), session.canAddOutput(output) else { session.commitConfiguration(); return nil }
            session.addInput(i); session.addOutput(output)
            if let c = output.connection(with: .video), c.isVideoRotationAngleSupported(90) { c.videoRotationAngle = 90 }
            session.commitConfiguration()
            angle = Double(d.activeFormat.videoFieldOfView)
        }
        if !session.isRunning { session.startRunning() }
        return angle
    }
    func close() { queue.async { if self.session.isRunning { self.session.stopRunning() } } }
    func photo() async -> Data? {
        await withCheckedContinuation { c in
            queue.async {
                let isFree = self.lock.withLock { if self.waiting == nil { self.waiting = c; return true }; return false }
                guard isFree else { c.resume(returning: nil); return }
                guard self.session.isRunning, self.output.connection(with: .video)?.isActive == true else { self.finish(nil); return }
                self.output.capturePhoto(with: AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg]), delegate: self)
            }
        }
    }
    func photoOutput(_ o: AVCapturePhotoOutput, didFinishProcessingPhoto p: AVCapturePhoto, error: (any Error)?) { finish(error == nil ? p.fileDataRepresentation() : nil) }
    private func finish(_ d: Data?) { let c = lock.withLock { let c = waiting; waiting = nil; return c }; c?.resume(returning: d) }
}
struct CameraPreview: UIViewRepresentable {
    let feed: CameraFeed
    final class Box: UIView {
        override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }
    func makeUIView(context: Context) -> Box {
        let v = Box()
        if let l = v.layer as? AVCaptureVideoPreviewLayer { l.session = feed.session; l.videoGravity = .resizeAspectFill }
        return v
    }
    func updateUIView(_ v: Box, context: Context) {}
}
/// Ligne d'horizon sur l'image : elle suit le monde, pas l'iPhone.
struct Horizon {
    /// En degrés. `field` : angle de champ du grand côté.
    let roll: Double, elevation: Double, field: Double
    /// Distance de l'horizon sous le centre, pour une image dont le grand côté mesure `long`. Nil s'il est hors champ.
    func drop(long: Double) -> Double? {
        guard abs(elevation) < 60 else { return nil }
        return tan(elevation * .pi / 180) * long / 2 / tan(field * .pi / 360)
    }
    /// La photo prise, avec l'horizon et les valeurs écrites dessus.
    func stamp(_ data: Data, _ lines: [String]) -> Data? {
        guard let i = UIImage(data: data) else { return nil }
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let s = i.size, k = s.width / 30
        return UIGraphicsImageRenderer(size: s, format: f).jpegData(withCompressionQuality: 0.9) { c in
            i.draw(in: CGRect(origin: .zero, size: s))
            if let d = drop(long: max(s.width, s.height)) {
                c.cgContext.saveGState()
                c.cgContext.translateBy(x: s.width / 2, y: s.height / 2); c.cgContext.rotate(by: -roll * .pi / 180)
                c.cgContext.setStrokeColor(UIColor.systemYellow.cgColor); c.cgContext.setLineWidth(k / 8)
                c.cgContext.strokeLineSegments(between: [CGPoint(x: -s.height, y: d), CGPoint(x: s.height, y: d)])
                c.cgContext.restoreGState()
            }
            let band = k * (Double(lines.count) * 1.5 + 1)
            UIColor.black.withAlphaComponent(0.6).setFill(); c.fill(CGRect(x: 0, y: s.height - band, width: s.width, height: band))
            for (n, t) in lines.enumerated() {
                (t as NSString).draw(at: CGPoint(x: k, y: s.height - band + k * (0.5 + Double(n) * 1.5)), withAttributes: [.font: UIFont.systemFont(ofSize: k, weight: n == 0 ? .bold : .regular), .foregroundColor: UIColor.white])
            }
        }
    }
}
/// Image de la caméra avec l'horizon, la croix de visée et le bouton photo.
struct SightView: View {
    let roll: Double, elevation: Double, lines: () -> [String], name: String
    @State private var feed = CameraFeed()
    @State private var field: Double?
    @State private var isRefused = false
    @State private var isTaking = false
    @State private var file: ExportFile?
    var body: some View {
        VStack(spacing: 12) {
            GeometryReader { g in
                ZStack {
                    if let field {
                        CameraPreview(feed: feed)
                        // L'image 3:4 couvre le cadre : sa hauteur réelle donne l'échelle.
                        let long = max(g.size.height, g.size.width * 4 / 3), isStraight = abs(LevelMath.offSquare(roll)) < 0.3
                        if let d = Horizon(roll: roll, elevation: elevation, field: field).drop(long: long) {
                            Rectangle().fill(isStraight ? .green : .yellow).frame(width: g.size.height * 2, height: 2).offset(y: d).rotationEffect(.degrees(-roll))
                        }
                        Image(systemName: "plus").font(.title).foregroundStyle(.white).shadow(radius: 2)
                    } else if isRefused {
                        ContentUnavailableView("Caméra indisponible", systemImage: "video.slash", description: Text("Autorisez la caméra dans Réglages › CYBER WATCH."))
                    } else { ProgressView() }
                }.frame(width: g.size.width, height: g.size.height)
            }.frame(height: 420).background(.black).clipShape(.rect(cornerRadius: 18)).accessibilityElement().accessibilityLabel("Image de la caméra")
            Button {
                let now = Horizon(roll: roll, elevation: elevation, field: field ?? 60), text = lines()
                isTaking = true
                Task {
                    if let d = await feed.photo(), let s = now.stamp(d, text) { file = try? ExportFile(name: name + ".jpg", data: s) }
                    isTaking = false
                }
            } label: { Label("Photo avec les valeurs", systemImage: "camera").frame(maxWidth: .infinity) }.buttonStyle(.bordered).controlSize(.large).disabled(field == nil || isTaking)
        }
        .task { field = await feed.open(); isRefused = field == nil }
        .onDisappear { feed.close() }
        .sheet(item: $file) { ShareSheet(file: $0) }
    }
}
