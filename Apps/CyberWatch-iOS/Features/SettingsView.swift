import CryptoSecurity
import CyberCore
import CyberDesign
import Database
import OSINT
import SwiftData
import SwiftUI

struct SettingsView: View {
    @Query private var settings: [SettingsRecord]
    var body: some View {
        Group { if let s = settings.first { SettingsForm(settings: s) } else { ProgressView() } }
            .navigationTitle("Réglages").cyberScreen()
    }
}

struct SettingsForm: View {
    @Environment(AppModel.self) private var app
    @Bindable var settings: SettingsRecord
    @Query(sort: \ScopeRecord.createdAt) private var scopes: [ScopeRecord]
    @State private var apiKey = ""
    @State private var hasKey = false
    @State private var addingScope = false

    var body: some View {
        List {
            Section {
                Toggle("Verrouiller avec Face ID", isOn: Binding(get: { settings.appLock }, set: { on in
                    // Vérifier l'identité avant tout changement évite de s'enfermer dehors, ou de désactiver le verrou à la volée.
                    Task {
                        do { try await app.services.gate.authenticate(reason: on ? "Activer le verrouillage" : "Désactiver le verrouillage"); settings.appLock = on; save() }
                        catch { app.services.message = error.localizedDescription }
                    }
                })).cyberRow()
                Toggle("Actions sensibles depuis la montre", isOn: Binding(get: { settings.allowSensitiveFromWatch }, set: { on in
                    guard on else { settings.allowSensitiveFromWatch = false; save(); return }
                    // Elles s'exécuteront ensuite sans Face ID : l'autoriser en demande un.
                    Task {
                        do { try await app.services.gate.authenticate(reason: "Autoriser les actions sensibles depuis la montre"); settings.allowSensitiveFromWatch = true; save() }
                        catch { app.services.message = error.localizedDescription }
                    }
                })).cyberRow()
                Toggle("Analyser automatiquement mes réseaux connus", isOn: $settings.autoScanKnownNetworks).cyberRow()
            } header: { Text("Sécurité") } footer: { Text("Les actions sensibles sont désactivées par défaut : redémarrer un serveur depuis la montre ne peut pas être protégé par Face ID.") }

            Section {
                ForEach(scopes) { s in
                    VStack(alignment: .leading) {
                        HStack { Text(s.label).font(.headline); Spacer(); if s.value?.isExpired(at: Date()) != false { Text("Expiré").font(.caption).foregroundStyle(CW.red) } }
                        Text(s.target).font(.caption.monospaced())
                        Text(s.justification + (s.expiresAt.map { " · jusqu'au \($0.formatted(date: .numeric, time: .omitted))" } ?? "")).font(.caption).foregroundStyle(CW.secondary)
                    }.cyberRow()
                }.onDelete { set in app.services.attempt { try set.map { scopes[$0] }.forEach(app.services.repository.delete); try app.audit.forgetUncovered() } }
                Button("Autoriser une cible", systemImage: "plus") { addingScope = true }.cyberRow()
            } header: { Text("Cibles autorisées") } footer: { Text("Aucune analyse, aucun audit ni aucune connexion à un serveur n'est possible en dehors de cette liste. Supprimer une cible efface ses appareils, analyses et audits.") }

            Section("Notifications") {
                Toggle("Activer", isOn: Binding(get: { settings.notificationsEnabled }, set: { on in
                    Task {
                        settings.notificationsEnabled = on ? await Notifier.requestAuthorization() : false
                        if on && !settings.notificationsEnabled { app.services.message = "Autorisez les notifications dans Réglages › Notifications › CYBER WATCH." }
                        save()
                    }
                })).cyberRow()
                if settings.notificationsEnabled {
                    Picker("Gravité minimale", selection: $settings.minimumNotificationSeverity) { ForEach(Severity.allCases) { Text($0.title).tag($0.rawValue) } }.cyberRow()
                    ForEach([ModuleID.network, .osint, .vulnerabilities, .servers]) { m in
                        Toggle(m.title, isOn: Binding(get: { !settings.mutedModules.contains(m.rawValue) }, set: { on in
                            settings.mutedModules.removeAll { $0 == m.rawValue }
                            if !on { settings.mutedModules.append(m.rawValue) }
                        })).cyberRow()
                    }
                }
            }
            Section {
                Picker("Résolveur DNS", selection: $settings.dnsProvider) { ForEach(DNSClient.Provider.allCases) { Text($0.title).tag($0.rawValue) } }.cyberRow()
                if hasKey { LabeledContent("Clé API NVD", value: "Enregistrée").cyberRow().swipeActions { Button("Supprimer", role: .destructive) { setKey(nil) } } }
                else {
                    SecureField("Clé API NVD (facultative)", text: $apiKey).cyberRow()
                    if !apiKey.isEmpty { Button("Enregistrer dans le trousseau") { setKey(apiKey) }.cyberRow() }
                }
            } header: { Text("Sources") } footer: { Text("Sans clé, le NVD limite à 5 requêtes par 30 secondes.") }

            Section("Données") { Stepper("Conserver l'historique \(settings.retentionDays) jours", value: $settings.retentionDays, in: 7...365, step: 7).cyberRow() }

            Section("Apple Watch") {
                LabeledContent("App installée", value: app.watch.link.isCounterpartInstalled ? "Oui" : "Non").cyberRow()
                LabeledContent("Joignable", value: app.watch.link.isReachable ? "Oui" : "Non").cyberRow()
                if let e = app.watch.link.lastError { Text(e).font(.caption).foregroundStyle(CW.orange).cyberRow() }
            }
            Section { NavigationLink("Partager un diagnostic") { DiagnosticView() }.cyberRow() } footer: { Text("Pour faire corriger ou améliorer l'app. Vous voyez tout avant l'envoi.") }
            Section { LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—").cyberRow() }
        }
        .onAppear { hasKey = ((try? app.services.secrets.load(SecretKey.nvdAPIKey)) ?? nil) != nil }
        .onDisappear(perform: save)
        .sheet(isPresented: $addingScope) { ScopeEditor() }
    }
    private func save() { app.services.attempt { try app.services.repository.save() } }
    private func setKey(_ k: String?) {
        app.services.attempt {
            if let k { try app.services.secrets.save(Data(k.trimmingCharacters(in: .whitespacesAndNewlines).utf8), for: SecretKey.nvdAPIKey) } else { try app.services.secrets.delete(SecretKey.nvdAPIKey) }
            hasKey = k != nil; apiKey = ""
        }
    }
}
