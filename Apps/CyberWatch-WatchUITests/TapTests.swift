import XCTest

/// Appuie vraiment sur les boutons de la montre : une capture montre qu'un bouton est dessiné, pas qu'il répond.
@MainActor
final class TapTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-map.satellite.accepted", "NO"]
        app.launch()
    }
    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name; a.lifetime = .keepAlways
        add(a)
    }
    private func openMap() {
        let row = app.buttons["Carte"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(app.buttons["Mes points"].waitForExistence(timeout: 20), "la carte ne s'ouvre pas")
        // La carte garde son dernier mode d'un test à l'autre.
        if app.buttons["Vue plan"].exists { app.buttons["Vue plan"].tap() }
        XCTAssertTrue(app.buttons["Vue satellite"].waitForExistence(timeout: 10))
    }

    func testSettingsOpenFromTheTop() {
        let gear = app.buttons["Ouvrir les réglages"].firstMatch
        XCTAssertTrue(gear.waitForExistence(timeout: 30))
        gear.tap()
        XCTAssertTrue(app.staticTexts["Couverture"].waitForExistence(timeout: 10) || app.descendants(matching: .any)["Synchroniser"].waitForExistence(timeout: 5))
        shot("reglages")
    }

    /// Rose, couronne, son, menu et bancs d'essai de l'écran Cymatique.
    func testCymaticsAnswersToCrownSoundAndMenu() {
        let row = app.buttons["Cymatique"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        let figure = app.images["Figure calculée"]
        XCTAssertTrue(figure.waitForExistence(timeout: 60), "aucune figure")
        func value() -> String { figure.value as? String ?? "" }
        XCTAssertTrue(value().hasPrefix("12 notes, ressemblance 0,"), value())
        shot("cyma-accord")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !value().hasPrefix("12 notes") }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [turned], timeout: 15), .completed, "la couronne ne change rien")
        print("COURONNE demi-tour : \(value())")
        app.buttons["Écouter le son"].tap()
        XCTAssertTrue(app.buttons["Couper le son"].waitForExistence(timeout: 10))
        sleep(2)
        XCTAssertTrue(app.buttons["Couper le son"].exists, "le son s'est arrêté seul")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["Couper le son"].tap()
        XCTAssertTrue(app.buttons["Écouter le son"].waitForExistence(timeout: 10))
        // Photo entière, puis figure entière.
        figure.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: figure.coordinate(withNormalizedOffset: .init(dx: 0.98, dy: 0.5)))
        shot("cyma-photo")
        func pick(_ name: String) {
            app.buttons["Choisir une figure"].tap()
            let b = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
            for _ in 0..<12 where !(b.exists && b.isHittable) { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(b.isHittable, "\(name) introuvable")
            b.tap()
        }
        pick("Strasbourg")
        XCTAssertTrue(figure.waitForExistence(timeout: 30))
        sleep(2); shot("cyma-strasbourg")
        pick("Image instantanée")
        XCTAssertTrue(figure.waitForExistence(timeout: 30))
        sleep(4); shot("cyma-instant")
        pick("Une seule fréquence")
        XCTAssertTrue(figure.waitForExistence(timeout: 30))
        sleep(4)
        let before = value()
        XCTAssertTrue(before.contains("Hz"), before); shot("cyma-seule")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.25)
        sleep(4)
        print("COURONNE quart de tour : \(before) -> \(value())")
        XCTAssertNotEqual(before, value())
        pick("Les 12 notes")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Hz'")).firstMatch.waitForExistence(timeout: 10))
        shot("cyma-notes")
        app.navigationBars.buttons.firstMatch.tap()
        let water = app.buttons["Eau"].firstMatch
        for _ in 0..<12 where !(water.exists && water.isHittable) { app.swipeUp(velocity: .slow) }
        water.tap()
        XCTAssertTrue(figure.waitForExistence(timeout: 30))
        sleep(2); shot("cyma-eau")
        pick("Plaque")
        XCTAssertTrue(figure.waitForExistence(timeout: 30))
        sleep(4); shot("cyma-plaque")
        XCTAssertTrue(value().contains("mode (2,1)"), value())
    }

    func testPlacesOpenOverThePlan() {
        openMap()
        app.buttons["Mes points"].tap()
        XCTAssertTrue(app.staticTexts["Ajoutez des points sur la carte de l'iPhone."].waitForExistence(timeout: 10))
        shot("points")
    }

    func testSatelliteShowsARealPhoto() {
        openMap()
        app.buttons["Vue satellite"].tap()
        let go = app.buttons["Continuer"]
        XCTAssertTrue(go.waitForExistence(timeout: 10), "l'accord n'est pas demandé")
        shot("satellite-accord")
        go.tap()
        XCTAssertTrue(app.buttons["Vue plan"].waitForExistence(timeout: 10), "le bouton n'a pas basculé")
        let photo = app.images["Photo aérienne"]
        XCTAssertTrue(photo.waitForExistence(timeout: 60), "aucune photo")
        shot("satellite")
        app.buttons["Mes points"].tap()
        XCTAssertTrue(app.staticTexts["Ajoutez des points sur la carte de l'iPhone."].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Vue plan"].waitForExistence(timeout: 10))
        app.buttons["Me localiser"].tap()
        app.buttons["Vue plan"].tap()
        XCTAssertTrue(app.buttons["Vue satellite"].waitForExistence(timeout: 10))
        XCTAssertFalse(photo.exists)
    }
}
