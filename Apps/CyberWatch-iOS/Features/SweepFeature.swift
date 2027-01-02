import BluetoothAnalyzer
import CyberDesign
import Survey
import SensorKit
import SwiftUI

/// Balayage d'une pièce : ce qui émet en Bluetooth, à vérifier puis à retrouver.
struct SweepView: View {
    @Environment(AppModel.self) private var app
    /// Appareils reconnus par la personne.
    @AppStorage("sweep.mine") private var mine = ""
    @State private var started: Date?
    @State private var results: [SweepItem]?
    /// Secondes réellement écoutées.
    @State private var heard = 0.0
    @State private var seen = 0
    @State private var done = 0
    private static let duration = 45.0
    /// Une écoute écourtée ne permet pas de conclure.
    private var isComplete: Bool { heard >= Self.duration - 1 }
    private var known: Set<UUID> { Set(mine.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }

    var body: some View {
        List {
            Section {
                VStack(spacing: 16) {
                    ZStack {
                        Circle().stroke(CW.stroke, lineWidth: 14)
                        Circle().trim(from: 0, to: min(1, heard / Self.duration)).stroke(CW.tint, style: StrokeStyle(lineWidth: 14, lineCap: .round)).rotationEffect(.degrees(-90)).animation(.linear(duration: 0.5), value: heard)
                        if started != nil { Reading(value: "\(seen)", detail: app.bluetooth.isListening ? "appareils captés" : "Activation du Bluetooth…").padding(30) }
                        else if let results { Reading(value: "\(results.count)", detail: results.isEmpty ? isComplete ? "rien de notable capté" : "rien à conclure" : "à vérifier", color: results.isEmpty ? CW.ink : CW.orange).padding(30) }
                        else { Image(systemName: "sensor.tag.radiowaves.forward").font(.system(size: 64)).foregroundStyle(CW.tint) }
                    }.frame(width: 220, height: 220)
                    if started != nil { Text("Faites lentement le tour de la pièce, iPhone à la main.").font(.callout).foregroundStyle(CW.secondary).multilineTextAlignment(.center); Button("Arrêter") { started = nil }.buttonStyle(.bordered) }
                    else { Button(results == nil ? "Balayer la pièce" : "Recommencer", systemImage: "dot.radiowaves.left.and.right") { begin() }.buttonStyle(.borderedProminent).controlSize(.large) }
                }.frame(maxWidth: .infinity).padding(.vertical, 8)
                if let p = app.bluetooth.problem { Label(p, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(CW.orange) }
            }.listRowBackground(Color.clear)
            if started == nil, let results {
                if !isComplete { Label("Balayage incomplet : \(Int(heard)) s d'écoute sur \(Int(Self.duration)). Gardez l'écran ouvert et recommencez.", systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(CW.orange).cyberRow() }
                if !results.isEmpty {
                    Section {
                        ForEach(results) { r in
                            NavigationLink { PeripheralView(id: r.id) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Label(r.title, systemImage: r.severity.symbol).font(.headline).foregroundStyle(r.severity.color)
                                    Text(r.reason).font(.subheadline).foregroundStyle(CW.secondary)
                                    Text("Signal \(r.rssi) dBm, \(r.rssi >= -60 ? "tout près" : r.rssi >= -75 ? "dans la pièce ou à côté" : "plus loin")").font(.caption.monospacedDigit())
                                }
                            }.cyberRow()
                            .swipeActions { Button("À moi", systemImage: "checkmark") { mine += r.id.uuidString + ","; self.results?.removeAll { $0.id == r.id } }.tint(CW.tint) }
                        }
                    } header: { Text("À vérifier") } footer: { Text("Touchez un appareil pour le retrouver. Glissez vers la gauche s'il est à vous.") }
                }
                Section("À la main") {
                    NavigationLink { MetalView() } label: { Label("Chercher du métal ou un aimant", systemImage: "wave.3.right") }.cyberRow()
                    ShareRecord { record(results) }.cyberRow()
                }
            }
            if !known.isEmpty, started == nil { Button("Oublier mes \(known.count) appareils reconnus", role: .destructive) { mine = "" }.cyberRow() }
            Note("Une liste vide ne garantit rien : un appareil éteint, filaire, en 4G ou en Wi-Fi ne se voit pas ici. Une annonce Bluetooth peut aussi mentir sur son nom.").listRowBackground(Color.clear)
        }
        .navigationTitle("Balayage").navigationBarTitleDisplayMode(.inline).cyberScreen()
        .sensoryFeedback(.success, trigger: done)
        .task(id: started) { await listen() }
    }
    private func record(_ r: [SweepItem]) -> InstrumentRecord {
        InstrumentRecord(tool: "Balayage", value: "\(r.count) à vérifier", details: ["\(seen) appareils captés en \(Int(heard)) s"] + (isComplete ? [] : ["Balayage incomplet"]) + r.map { "\($0.title) : \($0.reason) \($0.rssi) dBm" })
    }
    private func begin() { heard = 0; seen = 0; results = nil; started = Date() }
    private func listen() async {
        guard let start = started else { return }
        let radar = app.bluetooth
        // `start` dure tant que la radio écoute. La liste des outils la rend en revenant.
        if !radar.isScanning { Task { await radar.start() }; await Task.yield() }
        // Le compte ne démarre qu'à l'écoute ; 30 s de plus laissent le temps d'accepter la demande Bluetooth.
        var last = Date()
        while heard < Self.duration, Date().timeIntervalSince(start) < Self.duration + 30 {
            do { try await Task.sleep(for: .milliseconds(500)) } catch { break }
            let now = Date()
            // App suspendue : ce temps-là n'a pas été écouté.
            if radar.isListening { heard += min(1, now.timeIntervalSince(last)) }
            last = now; seen = radar.visible.values.count { $0.lastSeen >= start }
            if radar.problem != nil { break }
        }
        // Un nouveau balayage a pu être lancé entre-temps.
        guard started == nil || started == start, heard > 0 || radar.problem == nil else { started = nil; return }
        results = SweepItem.assess(radar.visible.values.filter { $0.lastSeen >= start }, known: known)
        started = nil
        if isComplete { done += 1 }
    }
}
