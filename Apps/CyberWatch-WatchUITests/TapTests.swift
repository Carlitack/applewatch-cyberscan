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
