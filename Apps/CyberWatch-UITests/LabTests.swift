import XCTest

/// Relie l'app à un serveur de labo inventé et ouvre chaque écran de la section Labo.
@MainActor
final class LabTests: XCTestCase {
    private var app: XCUIApplication!
    private var server: DemoServer!
    private var port: UInt16 = 0

    override func setUp() async throws {
        continueAfterFailure = false
        executionTimeAllowance = 480 // Douze pages, sur un Mac partagé.
        let file = try XCTUnwrap(Bundle(for: LabTests.self).url(forResource: "demo-lab", withExtension: "json"))
        server = try DemoServer(file: file)
        port = try await server.start()
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
        app.launch()
    }
    override func tearDown() async throws { server.stop() }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }
    private func see(_ e: XCUIElement, _ what: String, _ timeout: TimeInterval = 15) {
        if e.waitForExistence(timeout: timeout) { return }
        shot("99-manque-\(what)")
        XCTFail(what)
    }
    private func back() { app.navigationBars.buttons.firstMatch.tap() }
    /// Descend jusqu'à la ligne : SwiftUI ne crée pas ce qui est hors de l'écran.
    private func tap(_ label: String) {
        // Un titre de section peut porter le même nom : la ligne qui s'ouvre est un bouton.
        let link = app.buttons[label].firstMatch
        if !link.waitForExistence(timeout: 2), passwordOffer.exists { passwordOffer.tap(); _ = link.waitForExistence(timeout: 5) }
        let row = link.exists ? link : app.staticTexts[label].firstMatch
        reach(row)
        see(row, label, 5)
        row.tap()
    }
    private func reach(_ e: XCUIElement) {
        for _ in 0..<6 {
            // Cette fenêtre d'iOS cache toute l'app, y compris aux tests.
            if passwordOffer.exists { passwordOffer.tap(); _ = e.waitForExistence(timeout: 5) }
            if e.exists, e.isHittable { return }
            app.swipeUp()
        }
    }
    private func text(containing part: String) -> XCUIElement { app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch }

    /// Le refus dans la fenêtre d'iOS « Enregistrer le mot de passe ? », dans la langue du simulateur.
    private var passwordOffer: XCUIElement { app.buttons.matching(NSPredicate(format: "label IN {'Not Now', 'Plus tard', 'Pas maintenant'}")).firstMatch }

    private func pair() {
        app.tabBars.buttons["Outils"].tap()
        see(app.staticTexts["Relier mon serveur"], "le labo dans les outils")
        shot("60-outils")
        app.staticTexts["Relier mon serveur"].tap()
        see(app.navigationBars["Labo"], "page du labo")
        shot("61-relier")
        let address = app.textFields.element(boundBy: 0)
        see(address, "adresse")
        address.tap()
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 12) + "http://localhost:\(port)")
        app.buttons["Continuer"].firstMatch.tap()
        see(app.buttons["Utiliser ce serveur"], "vérification")
        shot("62-verifier")
        app.buttons["Utiliser ce serveur"].tap()
        see(app.navigationBars["Connexion"], "connexion")
        let name = app.textFields["Nom"], secret = app.secureTextFields["Mot de passe"]
        name.tap(); name.typeText("owner")
        secret.tap(); secret.typeText("demonstration")
        shot("63-connexion")
        app.buttons["Se connecter"].tap()
        see(app.navigationBars["Labo de démonstration"], "vue d'ensemble", 30)
        // iOS propose d'enregistrer le mot de passe quand il veut, parfois après l'ouverture de la page.
        if passwordOffer.waitForExistence(timeout: 6) { passwordOffer.tap() }
    }

    func testEveryScreenOfTheLab() {
        pair()
        shot("64-labo")
        for (i, screen) in ["Machines", "Constats", "Opérations", "Périmètres", "Agents", "Preuves", "Rapports", "Analyste IA", "Réseau du labo", "Menaces", "Historique", "Réglages du labo"].enumerated() {
            tap(screen)
            see(app.navigationBars[screen], screen)
            shot("7\(i < 10 ? "\(i)" : "9-\(i)")-\(screen)")
            back()
            see(app.navigationBars["Labo de démonstration"], "retour depuis \(screen)")
        }
        back()
        // La ligne du labo suit ce que dit le serveur, et arrive au Centre.
        see(text(containing: "1 constat grave"), "résumé dans les outils")
        app.tabBars.buttons["Centre"].tap()
        see(app.staticTexts["Labo : Labo de démonstration"], "labo au centre")
        shot("90-centre")
        XCTAssertEqual(Set(server.unknown), [], "demandes sans réponse enregistrée")
    }

    /// Une ligne d'une liste ouvre sa page, et l'arrêt d'urgence va jusqu'au serveur.
    func testDetailsOpenFromTheLists() {
        pair()
        tap("Machines")
        see(app.staticTexts["Raspberry Pi"].firstMatch, "machine")
        app.staticTexts["Raspberry Pi"].firstMatch.tap()
        see(app.navigationBars["Raspberry Pi"], "page de la machine")
        shot("80-machine")
        back(); back()
        tap("Constats")
        let finding = text(containing: "root")
        see(finding, "constat")
        finding.tap()
        see(app.navigationBars.matching(NSPredicate(format: "identifier CONTAINS 'root'")).firstMatch, "page du constat")
        shot("81-constat")
        back(); back()
        tap("Opérations")
        let operation = text(containing: "Vérifier les ports de la box")
        see(operation, "opération")
        operation.tap()
        see(app.navigationBars["Opération"], "page de l'opération")
        shot("82-operation")
        back(); back()
        tap("Réseau du labo")
        let onTheMap = app.buttons["Raspberry Pi, risque Élevé"]
        see(onTheMap, "machine sur le dessin")
        onTheMap.tap()
        see(app.navigationBars["Raspberry Pi"], "page ouverte depuis le dessin")
        back(); back()
        // Le vrai chemin de l'arrêt d'urgence : un motif, puis le bilan du serveur.
        let stop = app.buttons["Arrêt d’urgence"].firstMatch
        reach(stop)
        stop.tap()
        see(app.buttons["Tout arrêter"], "motif")
        let reason = app.textFields.firstMatch.exists ? app.textFields.firstMatch : app.textViews.firstMatch
        reason.tap(); reason.typeText("Essai")
        shot("83-arret")
        app.buttons["Tout arrêter"].tap()
        see(text(containing: "1 opération arrêtée"), "bilan")
        shot("84-bilan")
    }
}
