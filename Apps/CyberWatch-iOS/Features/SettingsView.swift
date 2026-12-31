import CyberDesign
import Database
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Query private var settings: [SettingsRecord]
    var body: some View {
        Group { if let s = settings.first { SettingsForm(settings: s) } else { ProgressView() } }
            .navigationTitle("Réglages").cyberScreen()
    }
}

private struct SettingsForm: View {
    @Environment(AppModel.self) private var app
    @Bindable var settings: SettingsRecord
    @State private var hasPrevious = PreviousData.isPresent
    @State private var isErasing = false
    @AppStorage(Faces.key) private var hidesFaces = false
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    var body: some View {
        List {
            Section("Apparence") {
                Picker("Apparence", selection: $appearance) { ForEach(Appearance.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }.pickerStyle(.segmented).cyberRow()
            }
            Section("Sécurité") {
                Toggle("Verrouiller avec Face ID", isOn: Binding(get: { settings.appLock }, set: { on in
                    // Vérifier l'identité avant tout changement évite de s'enfermer dehors, ou de désactiver le verrou à la volée.
                    Task {
                        do { try await app.services.gate.authenticate(reason: on ? "Activer le verrouillage" : "Désactiver le verrouillage"); settings.appLock = on; save() }
                        catch { app.services.message = error.localizedDescription }
                    }
                })).cyberRow()
            }
            Section {
                Stepper("Historique du radar : \(settings.retentionDays) jours", value: $settings.retentionDays, in: 7...365, step: 7).cyberRow()
            } footer: { Text("Les plans, les mesures, la carte et les trajets sont gardés tant que vous ne les supprimez pas.") }
            Section {
                Toggle("Flouter les visages", isOn: $hidesFaces).cyberRow()
            } header: { Text("Photos") } footer: { Text("Pour les prochains scans 3D et les photos ajoutées à une note. Le flou est définitif. L'iPhone peut manquer un visage : regardez les photos avant de les partager.") }
            Section {
                NavigationLink("Nom et logo") { LetterheadView() }.cyberRow()
            } header: { Text("Documents") } footer: { Text("En haut des dossiers et des estimations que vous partagez.") }
            Section {
                NavigationLink { OutboxView(outbox: app.outbox) } label: { LabeledContent("Envoi automatique", value: app.outbox.isOn ? "Activé" : "Non") }.cyberRow()
            } header: { Text("Scans 3D") } footer: { Text("Vers votre dépôt GitHub privé, si vous le réglez.") }
            BackupSection()
            Section("Apple Watch") {
                LabeledContent("App installée", value: app.watch.link.isCounterpartInstalled ? "Oui" : "Non").cyberRow()
                LabeledContent("Joignable", value: app.watch.link.isReachable ? "Oui" : "Non").cyberRow()
                if let e = app.watch.link.lastError { Text(e).font(.caption).foregroundStyle(CW.orange).cyberRow() }
            }
            if hasPrevious {
                Section {
                    Button("Effacer les données des anciens outils", systemImage: "trash", role: .destructive) { isErasing = true }.cyberRow()
                } footer: { Text("Réseau, serveurs, pentest, labo et Flipper Zero ne font plus partie de l'app. Leurs données sont encore sur cet iPhone, inutilisées.") }
            }
            Section { NavigationLink("Partager un diagnostic") { DiagnosticView() }.cyberRow() } footer: { Text("Pour faire corriger ou améliorer l'app. Vous voyez tout avant l'envoi.") }
            Section { LabeledContent("Version", value: Diagnostic.version).cyberRow() }
        }
        .onDisappear(perform: save)
        .confirmationDialog("Effacer ces données ?", isPresented: $isErasing, titleVisibility: .visible) {
            Button("Effacer", role: .destructive) { app.services.attempt { try PreviousData.erase() }; hasPrevious = PreviousData.isPresent }
        } message: { Text("Analyses du réseau, serveurs et leurs clés, projets de pentest, preuves et audits. Vos plans, mesures, points et trajets restent. C'est définitif.") }
    }
    private func save() { app.services.attempt { try app.services.repository.save() } }
}
