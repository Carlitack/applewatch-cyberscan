import CyberDesign
import SwiftUI
import WatchBridge
import WidgetKit

struct StatusEntry: TimelineEntry { let date: Date; let snapshot: PhoneSnapshot? }

/// Relit l'instantané écrit par l'app Watch ; celle-ci recharge la complication à chaque réception.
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
    private var count: String { "\(entry.snapshot?.plans.count ?? 0)" }
    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                VStack(spacing: 0) { Image(systemName: "viewfinder"); Text(count).font(.title3.bold()) }.accessibilityElement().accessibilityLabel("\(count) plans 3D")
            case .accessoryCorner:
                Image(systemName: "viewfinder").font(.title2).widgetLabel("\(count) plan(s) 3D")
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label("CYBER WATCH", systemImage: "viewfinder").font(.headline).foregroundStyle(CW.green)
                    if let p = entry.snapshot?.plans.first { Text(p.name).lineLimit(1); Text(p.detail).foregroundStyle(.secondary) } else { Text("Scannez sur l'iPhone") }
                }.frame(maxWidth: .infinity, alignment: .leading)
            default: Text("\(count) plan(s) 3D")
            }
        }.containerBackground(.black, for: .widget)
    }
}

@main
struct CyberWatchComplication: Widget {
    var body: some WidgetConfiguration {
        // Le nom interne ne change pas : une complication déjà posée sur un cadran reste en place.
        StaticConfiguration(kind: "status", provider: StatusProvider()) { StatusView(entry: $0) }
            .configurationDisplayName("Plans 3D").description("Vos derniers plans.")
            .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}
