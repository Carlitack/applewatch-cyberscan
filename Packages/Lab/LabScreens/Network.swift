#if os(iOS)
import LabEngine
import LabCore
import SwiftUI

struct NetworkView: View {
    @Environment(LabModel.self) private var model
    @State private var network = Loader<Network>()
    @State private var machines = Loader<Ranking>()
    /// The machine touched on the drawing.
    @State private var touched: Place?

    var body: some View {
        Loaded(loader: network, endpoint: model.api?.network) { n in
            let map = Topology(machines: Array((machines.value?.items ?? []).prefix(60)), links: n.links)
            if map.nodes.isEmpty {
                Text("Aucun lien connu. Demandez « Interfaces et voisins réseau » à un agent.").foregroundStyle(.secondary)
            } else {
                Section { Drawing(map: map) { touched = .asset($0) }.frame(height: 420).listRowInsets(EdgeInsets()) } footer: {
                    Text("Qui voit qui, d’après les machines qui ont un agent. Trait bleu : passe par cette passerelle. Un appareil hors de tout périmètre n’apparaît pas.")
                }
                Section("Liens") {
                    ForEach(map.edges, id: \.self) { e in
                        Open(.asset(e.from.id)) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(e.from.name) → \(e.to.name)")
                                if e.isGateway { Text("passerelle").font(.footnote).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
            if !map.alone.isEmpty {
                Section("Sans lien connu") { ForEach(map.alone, id: \.assetId) { a in Open(a.name, .asset(a.assetId)) } }
            }
        }
        .navigationTitle("Réseau du labo")
        .navigationDestination(item: $touched) { PlaceView(place: $0) }
        .task(id: model.revision) { await machines.load(model.api?.risks, from: model) }
    }
}

private struct Drawing: View {
    let map: Topology
    let open: (String) -> Void

    var body: some View {
        GeometryReader { box in
            let size = box.size
            Canvas { context, _ in
                for e in map.edges {
                    var line = Path()
                    line.move(to: Self.point(e.from, size))
                    line.addLine(to: Self.point(e.to, size))
                    context.stroke(line, with: .color(e.isGateway ? .blue : .gray.opacity(0.5)), lineWidth: e.isGateway ? 2 : 1)
                }
            }
            .accessibilityHidden(true) // The list below says the same.
            ForEach(map.nodes) { n in
                // Not a link: in a list, a link takes the whole width and gets an arrow.
                Button { open(n.id) } label: {
                    VStack(spacing: 2) {
                        Circle().fill(n.level.color).stroke(.background, lineWidth: 2).frame(width: 18, height: 18)
                        Text(n.name).font(.caption2).lineLimit(1).frame(maxWidth: 90)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(n.name), risque \(n.level.word)")
                .position(Self.point(n, size))
            }
        }
        .padding(.vertical, 20)
    }

    private static func point(_ n: Topology.Node, _ size: CGSize) -> CGPoint { CGPoint(x: n.x * size.width, y: n.y * size.height) }
}
#endif
