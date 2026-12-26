import CyberDesign
import LabCore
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

struct LabEntry: TimelineEntry { let date: Date; let state: WristSnapshot? }

struct LabProvider: TimelineProvider {
    func placeholder(in context: Context) -> LabEntry { LabEntry(date: .now, state: nil) }
    func getSnapshot(in context: Context, completion: @escaping (LabEntry) -> Void) { completion(LabEntry(date: .now, state: ComplicationStore.loadLab())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<LabEntry>) -> Void) {
        completion(Timeline(entries: [LabEntry(date: .now, state: ComplicationStore.loadLab())], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct LabStateView: View {
    @Environment(\.widgetFamily) private var family
    let state: WristSnapshot?
    private var grave: String { state.map { "\($0.grave)" } ?? "—" }
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) { Image(systemName: "server.rack"); Text(grave).font(.title3.bold()) }.accessibilityElement().accessibilityLabel("Labo : \(grave) constats graves")
            case .accessoryCorner:
                Image(systemName: "server.rack").font(.title2).widgetLabel(state == nil ? "Labo non connecté" : "\(grave) grave(s)")
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label(state?.workspace ?? "Labo", systemImage: "server.rack").font(.headline).foregroundStyle(CW.green).lineLimit(1)
                    if let s = state {
                        Text("\(grave) grave(s) · \(s.awaitingApproval) à décider")
                        Text("Reçu \(s.at, format: .relative(presentation: .named))").foregroundStyle(.secondary)
                    } else { Text("Connectez-vous sur l'iPhone") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            default: Text(state == nil ? "Labo" : "Labo : \(grave) grave(s)")
            }
        }.containerBackground(.black, for: .widget)
    }
}

struct LabComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "lab", provider: LabProvider()) { LabStateView(state: $0.state) }
            .configurationDisplayName("État du labo").description("Constats graves et opérations à décider.")
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

@main
struct CyberWatchComplications: WidgetBundle {
    var body: some Widget {
        CyberWatchComplication()
        LabComplication()
    }
}

struct CyberWatchComplication: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "status", provider: StatusProvider()) { StatusView(entry: $0) }
            .configurationDisplayName("État cyber").description("Score et alertes en attente.")
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}
