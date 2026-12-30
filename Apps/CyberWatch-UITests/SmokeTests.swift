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
    /// Vrai si l'élément montre autre chose qu'une couleur unie.
    private func isPainted(_ e: XCUIElement) -> Bool {
        guard let image = e.screenshot().image.cgImage else { return false }
        let n = 48
        var p = [UInt8](repeating: 0, count: n * n * 4)
        p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n)) }
        let green = stride(from: 1, to: p.count, by: 4).map { p[$0] }
        return Int(green.max() ?? 0) - Int(green.min() ?? 0) > 60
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
        open("Centre")
        app.navigationBars.buttons["Réglages"].tap()
        XCTAssertTrue(app.navigationBars["Réglages"].waitForExistence(timeout: 5)); shot("20-reglages")
    }

    func testPlanOpensInEveryView() {
        open("Outils")
        app.staticTexts["Plan 3D"].firstMatch.tap()
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 10)); shot("60-plan3d")
        plan.tap()
        let drawing = app.descendants(matching: .any)["Plan du niveau 1"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 10))
        XCTAssertEqual(drawing.value as? String, "Salon, 20,0 m². Chambre, 12,0 m²")
        shot("61-plan")
        app.buttons["Niveau 2"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Plan du niveau 2"].waitForExistence(timeout: 5))
        app.buttons["Niveau 1"].tap()
        app.buttons["3D"].tap()
        let volume = app.descendants(matching: .any)["Vue 3D du bâtiment"]
        XCTAssertTrue(volume.waitForExistence(timeout: 10))
        // Une vue présente peut être vide : ce sont les pixels qui comptent.
        var isDrawn = false
        for _ in 0..<15 where !isDrawn { sleep(2); isDrawn = isPainted(volume) }
        shot("62-3d")
        XCTAssertTrue(isDrawn, "la vue 3D est vide")
        app.buttons["Plan"].tap()

        // Correction d'échelle : le mur de 5 m en fait 5,10, la surface suit.
        let room = app.staticTexts["Salon"].firstMatch
        for _ in 0..<5 where !room.isHittable { app.swipeUp(velocity: .slow) }
        room.tap()
        let wall = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mur 1'")).firstMatch
        for _ in 0..<5 where !(wall.exists && wall.isHittable) { app.swipeUp(velocity: .slow) }
        wall.tap(); shot("63-piece")
        let fix = app.buttons["J'ai mesuré ce mur"]
        for _ in 0..<5 where !(fix.exists && fix.isHittable) { app.swipeUp(velocity: .slow) }
        fix.tap()
        let field = app.textFields["En mètres, par exemple 4,25"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("5,1")
        app.buttons["Corriger"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mur 1' AND label CONTAINS '5,10 m'")).firstMatch.waitForExistence(timeout: 5)); shot("64-echelle")
        app.navigationBars.buttons.firstMatch.tap()
        // La vraie mesure reste visible, et peut être annulée.
        let kept = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Mur 1, Salon' AND label CONTAINS '5,10 m'")).firstMatch
        for _ in 0..<6 where !kept.exists { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(kept.waitForExistence(timeout: 5)); shot("64b-verifie")

        let pdf = app.buttons["Plan coté (PDF)"]
        for _ in 0..<8 where !(pdf.exists && pdf.isHittable) { app.swipeUp(velocity: .slow) }
        shot("65-partager")
        pdf.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15), "la feuille de partage ne s'ouvre pas"); shot("66-feuille")
    }
    /// Le simulateur n'a pas de LiDAR : seules la présentation et la logique sont vérifiées, avec des points inventés.
    func testScanAndMeasureScreensOpen() {
        open("Outils")
        app.staticTexts["Plan 3D"].firstMatch.tap()
        app.staticTexts["Mesurer"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2,43 m"].waitForExistence(timeout: 10)); shot("70-mesure")
        app.buttons["Garder la mesure"].tap()
        let name = app.textFields["Nom, par exemple Porte d'entrée"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.typeText("Couloir")
        app.buttons["Garder"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Couloir'")).firstMatch.waitForExistence(timeout: 5))
        app.staticTexts["Scanner un bâtiment"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pièce finie"].waitForExistence(timeout: 10)); shot("71-scan")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Plan 3D"].waitForExistence(timeout: 5))
    }

    func testMapPointIsPlacedAndEdited() {
        open("Carte")
        let add = app.buttons["Ajouter un point"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        shot("50-carte")
        add.tap()
        XCTAssertTrue(app.staticTexts["Touchez la carte pour poser le point"].waitForExistence(timeout: 5))
        app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)).tap()
        let name = app.textFields["Nom du point"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "toucher la carte doit poser le point")
        name.tap(); name.typeText("Cabane")
        app.buttons["Point de vue"].firstMatch.tap()
        shot("51-point")
        app.buttons["Enregistrer"].firstMatch.tap()
        app.buttons["Mes points et trajets"].tap()
        XCTAssertTrue(app.staticTexts["Cabane"].waitForExistence(timeout: 5)); shot("52-mes-points")
        app.buttons["Fermer"].firstMatch.tap()
        // Vue satellite, puis une vraie recherche : dépend du service d'Apple, donc capturée sans être exigée.
        app.buttons["Vue de la carte"].tap()
        app.buttons["Satellite et rues"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        field.tap(); field.typeText("Place du Capitole Toulouse\n")
        _ = app.buttons["Itinéraire"].waitForExistence(timeout: 20)
        sleep(3); shot("53-recherche")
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
