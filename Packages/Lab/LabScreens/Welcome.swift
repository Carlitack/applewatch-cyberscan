#if os(iOS)
import LabEngine
import LabClient
import LabCore
import SwiftUI

/// Chooses the server.
struct PairView: View {
    @State private var address = "https://"
    @State private var authority = ""
    @State private var found: Server?
    @State private var problem: String?

    var body: some View {
        Form {
            Section {
                Text("Le labo surveille vos machines avec votre serveur et ses agents. Tout reste chez vous.").font(.callout).foregroundStyle(.secondary)
                Text("Dans le dashboard, ouvrez Réglages et affichez le code pour l’iPhone. Visez-le avec l’appareil photo : il ouvre cette app.")
                PasteButton(payloadType: String.self) { texts in
                    guard let text = texts.first else { return }
                    Task { @MainActor in look { try Server(pairing: text) } }
                }
            } header: { Text("Avec le code") } footer: { Text("Le bouton colle le lien que le dashboard affiche sous le code.") }
            Section {
                TextField("https://192.168.1.10:8444", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Empreinte de l’autorité", text: $authority, axis: .vertical).textInputAutocapitalization(.characters).autocorrectionDisabled().font(.callout.monospaced())
                Button("Continuer") { look { try Server(address: address, authority: authority.isEmpty ? nil : authority) } }
            } header: { Text("À la main") } footer: {
                Text("Sans empreinte, l’iPhone n’accepte qu’un certificat public. C’est « cyberwatchd fingerprint » qui l’affiche sur le serveur.")
            }
            if let problem { ProblemRow(problem) }
        }
        .navigationTitle("Labo")
        .sheet(item: $found) { server in NavigationStack { ConfirmServerView(server: server) } }
    }

    private func look(_ read: () throws -> Server) {
        problem = nil
        do { found = try read() } catch { problem = error.localizedDescription }
    }
}

/// Shows whom the phone is about to trust.
struct ConfirmServerView: View {
    @Environment(LabModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var problem: String?
    @State private var isTrying = false
    let server: Server

    var body: some View {
        Form {
            Section("Adresse") { Text(server.url.absoluteString).font(.body.monospaced()).textSelection(.enabled) }
            if let mark = server.readableAuthority {
                Section {
                    Text(mark).font(.callout.monospaced()).textSelection(.enabled)
                } header: { Text("Empreinte de l’autorité") } footer: { Text("Comparez-la avec celle du dashboard. L’iPhone refusera tout autre serveur.") }
            }
            if model.server != nil {
                Section { Label("Ce serveur remplacera l’actuel. L’iPhone oubliera la session et les données de l’ancien, fichiers en attente compris.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if let problem { ProblemRow(problem) }
            Button {
                isTrying = true
                Task {
                    do {
                        try await model.pair(with: server)
                        dismiss()
                    } catch { problem = error.localizedDescription }
                    isTrying = false
                }
            } label: { HStack { Text("Utiliser ce serveur").fontWeight(.semibold); if isTrying { Spacer(); ProgressView() } } }
                .disabled(isTrying)
        }
        .navigationTitle("Vérifier le serveur")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fermer") { dismiss() } } }
    }
}

struct SignInView: View {
    @Environment(LabModel.self) private var model
    @State private var username = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var isTrying = false

    var body: some View {
        Form {
            Section {
                TextField("Nom", text: $username).textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("Mot de passe", text: $password).textContentType(.password)
            } footer: { Text("\(model.server?.url.absoluteString ?? "")\nL’iPhone ne garde pas le mot de passe. La session dure 30 jours, et se ferme aussi depuis le dashboard.") }
            if let problem { ProblemRow(problem); TailscaleHint() }
            Button {
                isTrying = true
                problem = nil
                Task {
                    do { try await model.signIn(username: username, password: password, device: UIDevice.current.name) } catch { problem = error.localizedDescription }
                    password = ""
                    isTrying = false
                }
            } label: { HStack { Text("Se connecter").fontWeight(.semibold); if isTrying { Spacer(); ProgressView() } } }
                .disabled(username.isEmpty || password.isEmpty || isTrying)
            Section {
                Button("Changer de serveur", role: .destructive) {
                    Task { do { try await model.forget() } catch { problem = error.localizedDescription } }
                }
            }
        }
        .navigationTitle("Connexion")
    }
}
#endif
