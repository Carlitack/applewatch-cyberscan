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

    // MARK: Plan 3D

    func testSurveyWithoutPhoneSaysSo() {
        app.terminate()
        app.launchArguments += ["-cwScreen", "survey"]
        app.launch()
        XCTAssertTrue(app.staticTexts["iPhone injoignable"].waitForExistence(timeout: 30))
        app.buttons["Actualiser"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["iPhone injoignable"].exists)
        shot("plan3d-sans-iphone")
    }
    func testSurveyRemoteShowsScanAndMeasure() {
        for (kind, button, text) in [("scan", "Pièce finie", "Ralentissez"), ("mesure", "Prendre le point", "± 3 cm")] {
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-cwScreen", "survey", "-cwSurvey", kind]
            app.launch()
            let b = app.buttons[button].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout: 30), kind)
            XCTAssertTrue(b.isHittable, "le bouton principal doit être visible sans dérouler : \(visibleButtons())")
            XCTAssertTrue(app.staticTexts[text].exists || app.descendants(matching: .any)[text].exists, text)
            shot("plan3d-\(kind)")
        }
    }

    // MARK: Cymatique

    private var figure: XCUIElement { app.images["Figure calculée"] }
    private func openCymatics() {
        let row = app.buttons["Cymatique"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        for _ in 0..<6 where !row.isHittable { app.swipeUp(velocity: .slow) }
        row.tap()
        XCTAssertTrue(figure.waitForExistence(timeout: 60), "aucune figure")
    }
    private func value() -> String { figure.value as? String ?? "" }
    private func visibleButtons() -> [String] { app.buttons.allElementsBoundByIndex.map { "\($0.label)\($0.isHittable ? "" : " (cachée)")" } }
    /// Ouvre la liste et touche la ligne dont le nom commence par `name`.
    private func pick(_ name: String) {
        app.buttons["Choisir une figure"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chartres nord'")).firstMatch.waitForExistence(timeout: 15), "la liste ne s'ouvre pas : \(visibleButtons())")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
        // Un tiers d'écran à la fois : un balayage complet saute des lignes.
        // Descend, puis remonte si l'élan a dépassé la ligne ; `tap` finit d'amener à l'écran une ligne à demi visible.
        for i in 0..<28 where !row.exists {
            let from = i < 14 ? 0.75 : 0.42, to = i < 14 ? 0.42 : 0.75
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: to)))
        }
        if !row.exists { shot("cyma-liste-\(name)"); XCTFail("\(name) introuvable : \(visibleButtons())") }
        row.tap()
    }

    func testCymaticsAnswersToCrownAndSound() {
        openCymatics()
        XCTAssertTrue(value().hasPrefix("12 notes, ressemblance 0,"), value())
        shot("cyma-accord")
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.5)
        let turned = XCTNSPredicateExpectation(predicate: NSPredicate { [self] _, _ in MainActor.assumeIsolated { !value().hasPrefix("12 notes") } }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [turned], timeout: 15), .completed, "la couronne ne change rien")
        print("COURONNE demi-tour : \(value())")
        app.buttons["Écouter le son"].tap()
        XCTAssertTrue(app.buttons["Couper le son"].waitForExistence(timeout: 10))
        sleep(2)
        XCTAssertTrue(app.buttons["Couper le son"].exists, "le son s'est arrêté seul")
        XCTAssertFalse(app.alerts.firstMatch.exists)
        app.buttons["Couper le son"].tap()
        XCTAssertTrue(app.buttons["Écouter le son"].waitForExistence(timeout: 10))
        // Le doigt découvre la photo entière.
        figure.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: figure.coordinate(withNormalizedOffset: .init(dx: 0.98, dy: 0.5)))
        shot("cyma-photo")
    }

    func testCymaticsListChangesRoseAndDisplay() {
        openCymatics()
        app.buttons["Choisir une figure"].tap()
        sleep(2); shot("cyma-liste")
        app.swipeUp(velocity: .slow)
        shot("cyma-liste-2")
        let chartres = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Chartres nord'")).firstMatch
        for _ in 0..<4 where !(chartres.exists && chartres.isHittable) { app.swipeDown(velocity: .slow) }
        chartres.tap()
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        pick("Strasbourg")
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        XCTAssertTrue(app.staticTexts["Strasbourg"].waitForExistence(timeout: 10) || app.navigationBars["Strasbourg"].exists)
        sleep(2); shot("cyma-strasbourg")
        pick("Image instantanée")
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        sleep(4); shot("cyma-instant")
        XCTAssertTrue(value().contains("fréquences"), value())
        pick("Une seule fréquence")
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        sleep(4); shot("cyma-seule")
        let before = value()
        XCTAssertTrue(before.contains("Hz"), before)
        XCUIDevice.shared.rotateDigitalCrown(delta: 0.25)
        sleep(4)
        print("COURONNE quart de tour : \(before) -> \(value())")
        XCTAssertNotEqual(before, value())
        pick("Les 12 notes")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Hz'")).firstMatch.waitForExistence(timeout: 10))
        shot("cyma-notes")
    }

    func testCymaticsBenches() {
        openCymatics()
        pick("Eau")
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        XCTAssertTrue(value().hasPrefix("62,0 Hz, onde de"), value())
        shot("cyma-eau")
        pick("Plaque")
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        XCTAssertTrue(value().contains("mode (2,1)"), "figure d'un autre choix : \(value())")
        shot("cyma-plaque")
        pick("Membrane")
        XCTAssertTrue(figure.waitForExistence(timeout: 60))
        XCTAssertTrue(value().contains("mode (0,2)"), "figure d'un autre choix : \(value())")
        shot("cyma-membrane")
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
