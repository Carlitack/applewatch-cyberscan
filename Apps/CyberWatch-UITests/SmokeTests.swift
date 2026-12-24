import XCTest

/// Parcourt l'app réelle sur simulateur, avec une base vide en mémoire.
@MainActor
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-uiTesting", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"]
        app.launch()
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }
    private func open(_ title: String) {
        app.tabBars.buttons[title].tap()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5), title)
    }

    func testEveryScreenOpens() {
        XCTAssertTrue(app.staticTexts["Score de sécurité"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Analyser mon Wi-Fi"].exists)
        shot("01-centre")
        open("Réseau"); shot("02-reseau")
        open("Radar"); shot("03-radar")
        open("Outils"); shot("04-outils")
        for (i, tool) in ["Wi-Fi", "OSINT", "Vulnérabilités", "Serveurs", "Pentest"].enumerated() {
            app.staticTexts[tool].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[tool].waitForExistence(timeout: 5), tool)
            shot("1\(i)-\(tool)")
            app.navigationBars.buttons.firstMatch.tap()
        }
        open("Réglages"); shot("20-reglages")
    }

    func testScopeIsRequiredThenDeclared() {
        open("Réseau")
        XCTAssertFalse(app.buttons["Lancer l'analyse"].exists)
        app.buttons["Autoriser un réseau"].firstMatch.tap()
        let target = app.textFields["192.168.1.0/24, serveur.fr, *.exemple.fr"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap(); target.typeText("127.0.0.0/30")
        app.textFields["Nom (ex. Maison)"].tap(); app.textFields["Nom (ex. Maison)"].typeText("Boucle locale")
        XCTAssertFalse(app.buttons["Autoriser"].isEnabled, "l'attestation est obligatoire")
        let why = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Base de'")).firstMatch
        why.tap(); why.typeText("Appareil personnel")
        let attest = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Je possède'")).firstMatch
        attest.switches.firstMatch.exists ? attest.switches.firstMatch.tap() : attest.tap()
        shot("30-perimetre")
        app.buttons["Autoriser"].tap()
        let run = app.buttons["Lancer l'analyse"]
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        run.tap()
        // Analyse réelle de la boucle locale du simulateur : 127.0.0.1 refuse ou accepte, donc répond.
        // Le radar du réseau apparaît d'abord et repousse la liste hors de l'écran, où SwiftUI ne la crée pas encore.
        XCTAssertTrue(app.descendants(matching: .any)["Radar du réseau"].firstMatch.waitForExistence(timeout: 40))
        shot("31-radar-reseau")
        for _ in 0..<4 where !app.staticTexts["127.0.0.1"].exists { app.swipeUp() }
        XCTAssertTrue(app.staticTexts["127.0.0.1"].waitForExistence(timeout: 5))
        shot("31-resultat")
    }

    func testLiveOSINTLookup() {
        open("Outils")
        app.staticTexts["OSINT"].firstMatch.tap()
        let f = app.textFields["exemple.fr ou 9.9.9.9"]
        XCTAssertTrue(f.waitForExistence(timeout: 5))
        f.tap(); f.typeText("example.com\n")
        XCTAssertTrue(app.navigationBars["example.com"].waitForExistence(timeout: 60))
        shot("40-osint")
    }
}
