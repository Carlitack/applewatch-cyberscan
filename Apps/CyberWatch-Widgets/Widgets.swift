import CyberDesign
import SwiftUI
import WatchBridge
import WidgetKit

struct StatusEntry: TimelineEntry { let date: Date; let snapshot: DashboardSnapshot? }

/// Relit l'instantané écrit par l'app Watch ; celle-ci recharge les complications à chaque réception.
struct StatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> StatusEntry { StatusEntry(date: .now, snapshot: nil) }
    func getSnapshot(in context: Context, completion: @escaping (StatusEntry) -> Void) { completion(StatusEntry(date: .now, snapshot: ComplicationStore.load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<StatusEntry>) -> Void) {
        completion(Timeline(entries: [StatusEntry(date: .now, snapshot: ComplicationStore.load())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct StatusView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StatusEntry
    private var score: String { entry.snapshot?.score.map(String.init) ?? "—" }
    private var alerts: String { entry.snapshot.map { "\($0.alertCount)" } ?? "—" }
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                Gauge(value: Double(entry.snapshot?.score ?? 0), in: 0...100) { Image(systemName: "shield") } currentValueLabel: { Text(score) }.gaugeStyle(.accessoryCircular).tint(CW.green)
            case .accessoryCorner:
                Image(systemName: "shield.lefthalf.filled").font(.title2).widgetLabel("Score \(score) · \(alerts) alertes")
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label("CYBER WATCH", systemImage: "shield.lefthalf.filled").font(.headline).foregroundStyle(CW.green)
                    Text("Score \(score) · \(alerts) alerte(s)")
                    if let s = entry.snapshot { Text("Reçu \(s.date, format: .relative(presentation: .named))").foregroundStyle(.secondary) } else { Text("Ouvrez l'app") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            default: Text("Score \(score) · \(alerts) alertes")
            }
        }.containerBackground(.black, for: .widget)
    }
}

@main
struct CyberWatchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "status", provider: StatusProvider()) { StatusView(entry: $0) }
            .configurationDisplayName("État cyber").description("Score et alertes en attente.")
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}
