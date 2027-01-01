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
        XCTAssertTrue(app.navigationBars["Réglages"].waitForExistence(timeout: 15))
        // Plus bas dans la liste : la montre ne crée pas les lignes hors de l'écran.
        let sync = app.descendants(matching: .any)["Synchroniser"].firstMatch
        scroll { sync.exists }
        XCTAssertTrue(sync.exists)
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
        for (kind, button, text) in [("scan", "Pièce finie", "Ralentissez"), ("mesure", "Nouvelle mesure", "± 3 cm"), ("manque", "Pause", "Il manque un mur à droite, à 2 m"), ("direct", "Pause", "Il manque un mur à droite, à 2 m"), ("portes", "Scan 3D libre", "S'ouvre sur l'iPhone.")] {
            app.terminate()
            app.launchArguments = ["-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR", "-cwScreen", "survey", "-cwSurvey", kind]
            app.launch()
            let b = app.buttons[button].firstMatch
            XCTAssertTrue(b.waitForExistence(timeout: 30), kind)
            XCTAssertTrue(b.isHittable, "le bouton principal doit être visible sans dérouler : \(visibleButtons())")
            XCTAssertLessThanOrEqual(b.frame.maxY, app.frame.maxY + 1, "\(kind) : le bouton principal est coupé")
            XCTAssertTrue(app.staticTexts[text].exists || app.descendants(matching: .any)[text].exists, text)
            shot("plan3d-\(kind)")
        }
    }

    /// La note se dicte, ou se touche : la feuille se ferme dans les deux cas.
    func testNoteIsChosenOnTheWrist() {
        app.terminate()
        app.launchArguments += ["-cwScreen", "survey", "-cwSurvey", "note"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["Dicter"].firstMatch.waitForExistence(timeout: 30)); shot("plan3d-note")
        let ready = app.buttons["À mesurer"].firstMatch
        scroll { ready.exists && ready.isHittable }
        ready.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Dicter"].firstMatch.waitForNonExistence(timeout: 20), "la feuille reste ouverte")
    }
    func testVibrationsAreExplained() {
        app.terminate()
        app.launchArguments += ["-cwScreen", "survey", "-cwSurvey", "portes"]
        app.launch()
        let guide = app.descendants(matching: .any)["Ce que disent les vibrations"].firstMatch
        XCTAssertTrue(guide.waitForExistence(timeout: 30))
        scroll { guide.isHittable }
        guide.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Vibrations du scan"].firstMatch.waitForExistence(timeout: 20)); shot("plan3d-vibrations")
        let slow = app.buttons["Trop vite"].firstMatch
        scroll { slow.exists && slow.isHittable }
        slow.tap()
        XCTAssertTrue(slow.exists)
    }

    // MARK: Sorties

    private func openOuting(_ extra: [String]) {
        app.terminate()
        app.launchArguments += extra
        app.launch()
    }
    /// Descend par tiers d'écran, puis remonte. Le doigt s'arrête avant de se lever : sans cela, l'élan de la liste saute des lignes.
    private func scroll(until found: () -> Bool) {
        for i in 0..<48 {
            // Sans cette sortie, on relisait l'écran 48 fois : cent secondes sans toucher la montre avant l'appui.
            if found() { return }
            let from = i < 24 ? 0.75 : 0.42, to = i < 24 ? 0.42 : 0.75
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: from))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: to)), withVelocity: .slow, thenHoldForDuration: 0.3)
        }
    }
    /// Une ligne de liste peut être sous le bord de l'écran.
    private func reveal(_ e: XCUIElement) {
        scroll { e.exists && e.isHittable }
        XCTAssertTrue(e.exists && e.isHittable, "introuvable : \(visibleButtons())")
    }
    private func finishOuting() {
        app.buttons["Mesures"].tap()
        let stop = app.buttons["Terminer"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["Moyenne"].waitForExistence(timeout: 15) || stop.waitForExistence(timeout: 5), "les mesures ne s'ouvrent pas")
        shot("sortie-mesures")
        reveal(stop)
        stop.tap()
        // La même étiquette, dans la demande de confirmation.
        XCTAssertTrue(app.staticTexts["Terminer la sortie ?"].waitForExistence(timeout: 10), "la fin n'est pas confirmée")
        app.buttons.matching(identifier: "Terminer").allElementsBoundByIndex.last { $0.isHittable }?.tap()
    }

    func testOutingButtonsAnswer() {
        openOuting(["-cwScreen", "outing", "-cwDemo", "carte"])
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 40), "la sortie ne s'affiche pas")
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Reprendre"].waitForExistence(timeout: 10), "la pause ne répond pas")
        app.buttons["Reprendre"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        if app.buttons["Vue plan"].exists { app.buttons["Vue plan"].tap() }
        shot("sortie-plan")
        app.buttons["Vue satellite"].tap()
        XCTAssertTrue(app.buttons["Continuer"].waitForExistence(timeout: 10), "l'accord n'est pas demandé")
        app.buttons["Continuer"].tap()
        XCTAssertTrue(app.images["Photo aérienne"].waitForExistence(timeout: 60), "aucune photo")
        shot("sortie-satellite")
        app.buttons["Me suivre"].tap()
        app.buttons["Vue plan"].tap()
        XCTAssertTrue(app.buttons["Vue satellite"].waitForExistence(timeout: 10))
        finishOuting()
        XCTAssertTrue(app.buttons["Marche"].waitForExistence(timeout: 15), "la sortie ne se termine pas")
        reveal(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Démonstration'")).firstMatch)
        shot("sortie-enregistree")
    }

    func testOutingStartsFromTheHomeScreen() {
        // La liste ne crée pas les lignes hors de l'écran : attendre la première, puis descendre.
        XCTAssertTrue(app.buttons["Plan 3D"].firstMatch.waitForExistence(timeout: 30))
        let row = app.buttons["Sortie"].firstMatch
        reveal(row)
        row.tap()
        XCTAssertTrue(app.buttons["Marche"].waitForExistence(timeout: 15))
        app.buttons["Marche"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 15), "la sortie ne démarre pas")
        shot("sortie-depart")
        finishOuting()
        // Immobile, il n'y a rien à garder : l'app le dit au lieu d'enregistrer un trajet vide.
        XCTAssertTrue(app.staticTexts["Sortie trop courte : rien n'a été enregistré."].waitForExistence(timeout: 15))
    }

    // MARK: Cymatique

    private var figure: XCUIElement { app.images["Figure calculée"] }
    private func openCymatics() {
        // La liste ne crée pas les lignes hors de l'écran : attendre la première, puis descendre.
        XCTAssertTrue(app.buttons["Carte"].firstMatch.waitForExistence(timeout: 30))
        let row = app.buttons["Cymatique"].firstMatch
        reveal(row)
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
        // `tap` finit d'amener à l'écran une ligne à demi visible.
        scroll { row.exists }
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
