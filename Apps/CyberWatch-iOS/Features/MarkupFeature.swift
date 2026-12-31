import CyberDesign
import PencilKit
import SwiftUI

/// Photo d'une vue 3D, avant d'être annotée.
struct MarkupShot: Identifiable {
    let id = UUID()
    let name: String, image: UIImage
}

/// Feuille transparente posée sur la photo : stylo, surligneur, gomme et règle d'Apple.
@Observable
final class Ink: NSObject, PKCanvasViewDelegate {
    @ObservationIgnored let canvas = PKCanvasView()
    @ObservationIgnored private let tools = PKToolPicker(toolItems: [
        PKToolPickerInkingItem(type: .pen, color: .systemRed), PKToolPickerInkingItem(type: .marker, color: .systemYellow),
        PKToolPickerEraserItem(type: .vector), PKToolPickerRulerItem()])
    private(set) var isEmpty = true

    override init() {
        super.init()
        canvas.delegate = self
        canvas.drawingPolicy = .anyInput
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.isScrollEnabled = false
        // En mode sombre, l'encre changerait de couleur sur une photo qui, elle, ne change pas.
        canvas.overrideUserInterfaceStyle = .light
        canvas.accessibilityLabel = "Photo à annoter"
    }
    func open() {
        tools.addObserver(canvas)
        tools.setVisible(true, forFirstResponder: canvas)
        canvas.becomeFirstResponder()
    }
    func close() {
        tools.setVisible(false, forFirstResponder: canvas)
        tools.removeObserver(canvas)
        canvas.resignFirstResponder()
    }
    func undo() { canvas.undoManager?.undo() }
    func canvasViewDrawingDidChange(_ c: PKCanvasView) { isEmpty = c.drawing.strokes.isEmpty }

    /// La photo et le dessin réunis, dans la taille de la photo.
    func merged(with photo: UIImage) -> UIImage {
        let box = canvas.bounds
        guard !isEmpty, box.width > 0 else { return photo }
        let format = UIGraphicsImageRendererFormat()
        format.scale = photo.scale
        return UIGraphicsImageRenderer(size: photo.size, format: format).image { _ in
            let whole = CGRect(origin: .zero, size: photo.size)
            photo.draw(in: whole)
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                canvas.drawing.image(from: box, scale: photo.size.width * photo.scale / box.width).draw(in: whole)
            }
        }
    }
}

struct MarkupSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let shot: MarkupShot
    @State private var ink: Ink?
    @State private var file: ExportFile?
    var body: some View {
        NavigationStack {
            Image(uiImage: shot.image).resizable().scaledToFit()
                .overlay { if let ink { Hosted(view: ink.canvas) } }
                .clipShape(.rect(cornerRadius: 12)).accessibilityElement(children: .contain)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).padding()
                .background(CW.background)
                .navigationTitle("Annoter").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Annuler le dernier trait", systemImage: "arrow.uturn.backward") { ink?.undo() }.disabled(ink?.isEmpty != false)
                        Button("Partager", systemImage: "square.and.arrow.up") { share() }
                    }
                }
        }
        // Un trait vers le bas ne doit pas fermer la feuille.
        .interactiveDismissDisabled()
        .onAppear { if ink == nil { ink = Ink() } }
        .task(id: ink == nil) {
            // Les outils ne s'ouvrent que pour une vue déjà à l'écran.
            guard let ink else { return }
            for _ in 0..<20 where ink.canvas.window == nil { try? await Task.sleep(for: .milliseconds(50)) }
            ink.open()
        }
        .onDisappear { ink?.close() }
        .sheet(item: $file, onDismiss: { ink?.open() }) { ShareSheet(file: $0) }
    }
    private func share() {
        guard let d = (ink?.merged(with: shot.image) ?? shot.image).pngData() else { return }
        file = app.survey.export("\(shot.name).png", d)
    }
}
