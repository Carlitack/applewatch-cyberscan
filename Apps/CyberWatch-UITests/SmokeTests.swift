import XCTest

/// Parcourt l'app réelle sur simulateur, avec une base vide en mémoire.
@MainActor
final class SmokeTests: XCTestCase {
    private var app: XCUIApplication!
    override func setUp() async throws {
        continueAfterFailure = false
        // Un simulateur fraîchement démarré peut mettre plus d'une minute à ouvrir l'app.
        executionTimeAllowance = 480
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
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 20), title)
    }

    private func button(_ start: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }

    /// Un scan s'ouvre sur son plan : passe à la surface, après un tour par la visite si `visit` donne un nom de capture.
    private func showScan(visit: String? = nil) {
        XCTAssertTrue(app.buttons["Visite"].waitForExistence(timeout: 240), "le scan ne s'ouvre pas")
        if let visit {
            app.buttons["Visite"].tap()
            XCTAssertTrue(app.buttons["Quitter la visite"].waitForExistence(timeout: 240), "la visite ne s'ouvre pas"); sleep(2); shot(visit)
        }
        app.buttons["Scan"].firstMatch.tap()
    }

    func testEveryScreenOpens() {
        XCTAssertTrue(app.staticTexts["Bâtiment d'essai"].waitForExistence(timeout: 30)); shot("01-projets")
        app.navigationBars.buttons["Réglages"].tap()
        XCTAssertTrue(app.navigationBars["Réglages"].waitForExistence(timeout: 20)); shot("20-reglages")
        let send = button("Envoi automatique")
        for _ in 0..<4 where !(send.exists && send.isHittable) { app.swipeUp() }
        send.tap()
        XCTAssertTrue(app.navigationBars["Envoi des scans"].waitForExistence(timeout: 20)); shot("21-envoi")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Réglages"].waitForExistence(timeout: 20))
        app.navigationBars.buttons.firstMatch.tap()
        open("Scanner"); shot("02-scanner")
        open("Outils"); shot("04-outils")
        for (i, (tool, title)) in [("Niveau", "Niveau"), ("Détecteur de métal", "Détecteur de métal"), ("Sonomètre", "Sonomètre"), ("Vibrations", "Vibrations"), ("Baromètre", "Baromètre"), ("Boussole", "Boussole"), ("Podomètre", "Podomètre"), ("Secousse", "Secousse"), ("Balayage", "Balayage"), ("Retour au point", "Retour au point"), ("Mesures gardées", "Mesures gardées"), ("Radar Bluetooth", "Radar"), ("Réglages", "Réglages"), ("Diagnostic", "Diagnostic")].enumerated() {
            for _ in 0..<3 where !(app.staticTexts[tool].firstMatch.exists && app.staticTexts[tool].firstMatch.isHittable) { app.swipeUp() }
            app.staticTexts[tool].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 20), tool)
            shot("1\(i)-\(title)")
            app.navigationBars.buttons.firstMatch.tap()
            let isBack = app.navigationBars["Outils"].waitForExistence(timeout: 15)
            if !isBack { shot("1\(i)-retour-impossible") }
            XCTAssertTrue(isBack, "retour depuis \(tool)")
        }
    }

    /// Un iPhone en mode sombre : aucun écran ne reste blanc, aucun texte ne disparaît. Les images se regardent.
    func testDarkScreens() {
        app.terminate()
        app.launchArguments += ["-appearance", "dark"]
        app.launch()
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30)); shot("s1-projets")
        XCTAssertLessThan(brightness(), 0.35, "l'app reste claire")
        open("Scanner"); shot("s2-scanner")
        open("Carte"); sleep(4); shot("s3-carte")
        open("Accueil"); plan.tap()
        XCTAssertTrue(app.descendants(matching: .any)["Plan du niveau 1"].waitForExistence(timeout: 30)); shot("s4-plan")
        app.buttons["3D"].tap()
        XCTAssertTrue(app.buttons["Ouvrir la maquette"].waitForExistence(timeout: 30)); app.buttons["Ouvrir la maquette"].tap()
        XCTAssertTrue(app.buttons["Toutes les cotes"].waitForExistence(timeout: 20)); sleep(4); shot("s5-maquette")
        app.buttons["Toutes les cotes"].tap(); sleep(2); shot("s5-cotes"); app.buttons["Toutes les cotes"].tap()
        app.buttons["Ajouter un meuble"].tap()
        XCTAssertTrue(app.staticTexts["Canapé"].waitForExistence(timeout: 10)); sleep(1); shot("s5-meubles"); app.staticTexts["Canapé"].tap()
        XCTAssertTrue(app.staticTexts["Profondeur"].waitForExistence(timeout: 15)); sleep(3); shot("s5-canape")
        app.buttons["Visiter"].firstMatch.tap(); walk("s6-visite")
        app.buttons["Fermer"].firstMatch.tap()
        let quote = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Estimer des travaux'")).firstMatch
        for _ in 0..<6 where !(quote.exists && quote.isHittable) { app.swipeUp(velocity: .slow) }
        shot("s7-plan-bas"); quote.tap()
        XCTAssertTrue(app.navigationBars["Estimation"].waitForExistence(timeout: 20)); shot("s7-estimation")
        open("Scanner"); button("Scan 3D libre").tap()
        XCTAssertTrue(app.buttons["Commencer"].waitForExistence(timeout: 30)); app.buttons["Commencer"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label MATCHES '[1-9][0-9].* m² relevés'")).firstMatch.waitForExistence(timeout: 90)); shot("s8-scan")
        app.buttons["Terminer"].tap()
        showScan(visit: "s9-visite")
        let volume = app.descendants(matching: .any)["Vue 3D du scan"].firstMatch
        XCTAssertTrue(volume.waitForExistence(timeout: 240), "le scan ne s'ouvre pas"); sleep(4); shot("s9-photos")
        app.buttons["Relief"].tap(); sleep(3); shot("s9-relief")
    }
    /// Clarté moyenne de l'écran, de 0 à 1.
    private func brightness() -> Double {
        guard let image = app.screenshot().image.cgImage else { return 1 }
        let n = 32
        var p = [UInt8](repeating: 0, count: n * n * 4)
        p.withUnsafeMutableBytes { (r: UnsafeMutableRawBufferPointer) in
            CGContext(data: r.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        }
        return stride(from: 1, to: p.count, by: 4).reduce(0.0) { $0 + Double(p[$1]) } / Double(n * n) / 255
    }

    func testPlanOpensInEveryView() {
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30))
        plan.tap()
        // Pendant l'ouverture, la vignette de la liste et le plan portent le même nom : on attend que la liste soit partie.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH \"Bâtiment d'essai, \"")).firstMatch.waitForNonExistence(timeout: 30), "la liste est restée")
        let drawing = app.descendants(matching: .any)["Plan du niveau 1"]
        XCTAssertTrue(drawing.waitForExistence(timeout: 30))
        XCTAssertEqual(drawing.value as? String, "Salon, 20,0 m². Chambre, 12,0 m²")
        shot("61-plan")
        app.buttons["Niveau 2"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Plan du niveau 2"].waitForExistence(timeout: 20)); shot("61b-combles")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sans le sol sous 1,80 m'")).firstMatch.exists, "la surface sous 1,80 m n'est pas dite")
        app.buttons["Niveau 1"].tap()
        app.buttons["3D"].tap()
        let volume = app.descendants(matching: .any)["Vue 3D du bâtiment"]
        XCTAssertTrue(volume.waitForExistence(timeout: 30))
        // Une vue présente peut être vide : ce sont les pixels qui comptent.
        var isDrawn = false
        for _ in 0..<15 where !isDrawn { sleep(2); isDrawn = isPainted(volume) }
        shot("62-3d")
        XCTAssertTrue(isDrawn, "la vue 3D est vide")

        // Maquette plein écran : cotes, meuble ajouté puis annulé.
        app.buttons["Ouvrir la maquette"].tap()
        XCTAssertTrue(app.buttons["Toutes les cotes"].waitForExistence(timeout: 20)); sleep(4); shot("62a-maquette")
        app.buttons["Toutes les cotes"].tap(); sleep(2); shot("62a-cotes")
        app.buttons["Toutes les cotes"].tap()
        app.buttons["Ajouter un meuble"].tap()
        let sofa = app.staticTexts["Canapé"]
        XCTAssertTrue(sofa.waitForExistence(timeout: 10)); shot("62a-meubles"); sofa.tap()
        XCTAssertTrue(app.staticTexts["Profondeur"].waitForExistence(timeout: 15), "le canapé ajouté n'est pas choisi"); sleep(3); shot("62a-canape")
        app.buttons["Modifier"].tap()
        XCTAssertTrue(app.textFields["Largeur"].waitForExistence(timeout: 10)); shot("62a-dimensions"); app.buttons["OK"].firstMatch.tap()
        app.buttons["Annuler la retouche"].tap()
        XCTAssertTrue(app.staticTexts["Profondeur"].waitForNonExistence(timeout: 10), "l'annulation laisse le canapé")
        app.buttons["Vue de dessus"].tap(); sleep(2); shot("62a-dessus")
        // Le sol et la couleur des murs se choisissent en touchant une pièce.
        let house = app.descendants(matching: .any).matching(identifier: "Vue 3D du bâtiment").allElementsBoundByIndex.last ?? volume
        touch(house, until: app.buttons["Sol et murs"], "toucher la maquette ne montre pas la pièce")
        app.buttons["Sol et murs"].tap()
        XCTAssertTrue(app.buttons["Bâtons rompus"].waitForExistence(timeout: 15)); app.buttons["Bâtons rompus"].tap(); app.buttons["Sable"].tap(); sleep(3); shot("62a-sol-et-murs")
        XCTAssertTrue(app.buttons["Automatique"].exists, "le choix n'est pas gardé"); app.buttons["OK"].firstMatch.tap(); sleep(1); shot("62a-decor")
        // Une mesure prise au doigt reste avec le bâtiment.
        app.buttons["Mesurer"].tap()
        house.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.42)).tap(); sleep(1)
        house.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.55)).tap()
        XCTAssertTrue(app.buttons["Garder"].waitForExistence(timeout: 15), "la mesure n'est pas prise"); shot("62c-mesure")
        app.buttons["Garder"].tap()
        XCTAssertTrue(app.buttons["Mesures gardées (1)"].waitForExistence(timeout: 15)); shot("62c-mesure-gardee")
        app.buttons["Mesures gardées (1)"].tap()
        XCTAssertTrue(app.navigationBars["Mesures gardées"].waitForExistence(timeout: 15)); shot("62d-mesures"); app.buttons["OK"].firstMatch.tap()
        // Un dégât : trois points autour de la tache, puis son nom. Il se referme seul et dit sa surface.
        for (x, y) in [(0.44, 0.44), (0.54, 0.44), (0.5, 0.54)] { house.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap(); sleep(1) }
        XCTAssertTrue(app.buttons["Signaler un dégât"].waitForExistence(timeout: 15), "aucun dégât à signaler"); app.buttons["Signaler un dégât"].tap()
        XCTAssertTrue(app.buttons["Humidité"].waitForExistence(timeout: 15)); shot("62e-degat-choix"); app.buttons["Humidité"].tap()
        XCTAssertTrue(app.buttons["Mesures gardées (2)"].waitForExistence(timeout: 15), "le dégât n'est pas gardé"); sleep(1); shot("62e-degat")
        app.buttons["Mesures gardées (2)"].tap()
        XCTAssertTrue(app.staticTexts["Dégâts"].waitForExistence(timeout: 15)); shot("62e-degats-liste"); app.buttons["OK"].firstMatch.tap()
        app.buttons["Terminer"].tap()
        // Une photo se dessine au doigt : un trait rend « annuler » possible, puis l'enlève.
        app.buttons["Partager"].tap(); app.buttons["Photo à annoter"].tap()
        let paper = app.descendants(matching: .any)["Photo à annoter"].firstMatch, undo = app.buttons["Annuler le dernier trait"]
        XCTAssertTrue(app.navigationBars["Annoter"].waitForExistence(timeout: 15)); XCTAssertTrue(paper.waitForExistence(timeout: 15)); XCTAssertFalse(undo.isEnabled); sleep(2)
        paper.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)).press(forDuration: 0.1, thenDragTo: paper.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.4)))
        XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: true, timeout: 10), "le trait n'est pas dessiné"); shot("62f-annoter")
        undo.tap(); XCTAssertTrue(undo.wait(for: \.isEnabled, toEqual: false, timeout: 10), "le trait reste")
        app.navigationBars["Annoter"].buttons["Fermer"].tap(); XCTAssertTrue(app.navigationBars["Annoter"].waitForNonExistence(timeout: 15))
        // La vidéo se lance, avance et s'arrête quand on le demande.
        app.buttons["Partager"].tap(); app.buttons["Vidéo"].tap()
        XCTAssertTrue(app.navigationBars["Vidéo"].waitForExistence(timeout: 15)); shot("62e-video")
        app.buttons["Créer la vidéo"].tap()
        XCTAssertTrue(app.buttons["Arrêter"].waitForExistence(timeout: 20)); sleep(2); shot("62e-video-en-cours")
        if app.buttons["Arrêter"].exists { app.buttons["Arrêter"].tap() }
        XCTAssertTrue(app.buttons["Créer la vidéo"].waitForExistence(timeout: 30) || app.buttons["Partager la vidéo"].exists, "la vidéo ne s'arrête pas")
        app.navigationBars["Vidéo"].buttons["Fermer"].tap()
        XCTAssertTrue(app.navigationBars["Vidéo"].waitForNonExistence(timeout: 15))
        app.buttons["Fermer"].tap()

        app.buttons["Visiter"].firstMatch.tap()
        walk("62b-visite-plan")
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
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.typeText("5,1")
        app.buttons["Corriger"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mur 1' AND label CONTAINS '5,10 m'")).firstMatch.waitForExistence(timeout: 20)); shot("64-echelle")
        app.navigationBars.buttons.firstMatch.tap()
        // La vraie mesure reste visible, et peut être annulée.
        let kept = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Mur 1, Salon' AND label CONTAINS '5,10 m'")).firstMatch
        for _ in 0..<6 where !kept.exists { app.swipeDown(velocity: .slow) }
        XCTAssertTrue(kept.waitForExistence(timeout: 20)); shot("64b-verifie")

        let pdf = app.buttons["Plan coté (PDF)"]
        for _ in 0..<8 where !(pdf.exists && pdf.isHittable) { app.swipeUp(velocity: .slow) }
        shot("65-partager")
        pdf.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 15), "la feuille de partage ne s'ouvre pas"); shot("66-feuille")
    }
    /// Un prix écrit, une estimation chiffrée, puis le dossier complet au nom de la personne.
    func testQuoteAndReportAreMade() {
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30)); plan.tap()
        let quote = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Estimer des travaux'")).firstMatch
        for _ in 0..<6 where !(quote.exists && quote.isHittable) { app.swipeUp(velocity: .slow) }
        quote.tap()
        XCTAssertTrue(app.navigationBars["Estimation"].waitForExistence(timeout: 20)); shot("74-estimation")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Prix à écrire'")).firstMatch.tap()
        // iOS lit d'abord le titre de la ligne, puis le nom du champ.
        let price = app.textFields.matching(NSPredicate(format: "label BEGINSWITH 'Prix hors taxes'")).firstMatch
        XCTAssertTrue(price.waitForExistence(timeout: 15)); price.tap()
        price.typeText("25"); shot("74b-prix")
        XCTAssertEqual(price.value as? String, "25")
        app.navigationBars["Ligne"].buttons["OK"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'à 25'")).firstMatch.waitForExistence(timeout: 15), "le prix n'est pas compté"); shot("74c-estimation-chiffree")
        app.navigationBars.buttons.firstMatch.tap()
        let whole = app.buttons["Dossier complet (PDF)"]
        for _ in 0..<8 where !(whole.exists && whole.isHittable) { app.swipeUp(velocity: .slow) }
        whole.tap()
        XCTAssertTrue(app.navigationBars["Dossier complet"].waitForExistence(timeout: 20)); shot("75-dossier")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Nom et logo'")).firstMatch.tap()
        let name = app.textFields["Nom ou entreprise"]
        XCTAssertTrue(name.waitForExistence(timeout: 15)); name.tap(); name.typeText("Atelier d'essai"); shot("75b-nom-et-logo")
        app.navigationBars["Vos documents"].buttons.firstMatch.tap()
        app.buttons["Créer le dossier"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 60), "le dossier n'est pas écrit"); shot("75c-dossier-pret")
    }
    /// Un plan déjà scanné se pose sur la photo aérienne, se tourne, puis part en fichier de carte. L'endroit s'oublie ensuite.
    func testPlanIsPlacedOnTheMap() {
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30)); plan.tap()
        let put = app.buttons["Poser le plan sur la carte"]
        for _ in 0..<10 where !(put.exists && put.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(app.buttons["Carte (GeoJSON)"].exists)
        put.tap()
        let keep = app.buttons["Enregistrer"]
        XCTAssertTrue(keep.waitForExistence(timeout: 20)); XCTAssertFalse(keep.isEnabled); XCTAssertTrue(app.staticTexts["Pas encore posé"].exists)
        app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)).tap()
        XCTAssertTrue(app.staticTexts["Posé à la main"].waitForExistence(timeout: 20)); XCTAssertTrue(keep.isEnabled)
        app.sliders["Sens du plan"].adjust(toNormalizedSliderPosition: 0.3); shot("67-endroit")
        keep.tap()
        let fix = app.buttons["Corriger l'endroit"], map = app.buttons["Carte (GeoJSON)"]
        // La carte s'ajoute au-dessus : le bouton descend, parfois hors de l'écran.
        XCTAssertTrue(keep.waitForNonExistence(timeout: 20)); sleep(3); shot("67b-endroit-garde")
        for _ in 0..<4 where !(fix.exists && fix.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(fix.exists, "l'endroit n'est pas gardé")
        for _ in 0..<6 where !(map.exists && map.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(app.buttons["Google Earth (KML)"].exists); shot("67c-fichiers-de-carte")
        for _ in 0..<6 where !(fix.exists && fix.isHittable) { app.swipeDown(velocity: .slow) }
        fix.tap()
        app.buttons["Oublier l'endroit"].tap()
        XCTAssertTrue(put.waitForExistence(timeout: 20)); XCTAssertFalse(map.exists)
    }
    /// Creux et bosses : dits en mots et dessinés, dans la pièce comme dans la fiche de précision.
    func testFlawsAndPrecisionSheet() {
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30))
        plan.tap()
        let sheet = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fiche de précision'")).firstMatch
        for _ in 0..<5 where !(sheet.exists && sheet.isHittable) { app.swipeUp(velocity: .slow) }
        sheet.tap()
        XCTAssertTrue(app.navigationBars["Fiche de précision"].waitForExistence(timeout: 20)); shot("67-fiche")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Bosse de 17 mm'")).firstMatch.waitForExistence(timeout: 20))
        app.navigationBars.buttons.firstMatch.tap()
        // Métré : 45 m² de murs, moins une porte et une fenêtre.
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Métré'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Métré"].waitForExistence(timeout: 20)); shot("70-metre")
        let door = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'P1 · Porte'")).firstMatch
        for _ in 0..<5 where !door.exists { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(door.exists, "la porte manque au tableau"); shot("71-ouvertures")
        app.navigationBars.buttons.firstMatch.tap()
        // Un canapé passe tout juste une porte de 90 cm, un lave-linge sans peine.
        let furniture = app.buttons["Ce meuble passe-t-il ?"].firstMatch
        XCTAssertTrue(furniture.waitForExistence(timeout: 20)); furniture.tap()
        func answer(_ start: String) -> XCUIElement { app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch }
        XCTAssertTrue(app.buttons["Vérifier"].waitForExistence(timeout: 20)); app.buttons["Vérifier"].tap()
        XCTAssertTrue(answer("C'est juste").waitForExistence(timeout: 60), "pas de réponse pour le canapé"); shot("73-meuble")
        app.swipeUp(); sleep(1); shot("73b-meuble-trajet"); app.swipeDown()
        app.buttons["Choisir un meuble courant"].tap(); app.buttons["Lave-linge"].tap()
        XCTAssertTrue(app.buttons["Vérifier"].waitForExistence(timeout: 20)); app.buttons["Vérifier"].tap()
        XCTAssertTrue(answer("Il passe").waitForExistence(timeout: 60), "pas de réponse pour le lave-linge")
        app.navigationBars.buttons.firstMatch.tap()
        let room = app.staticTexts["Salon"].firstMatch
        for _ in 0..<5 where !room.isHittable { app.swipeUp(velocity: .slow) }
        room.tap()
        let wall = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Bosse de 17 mm'")).firstMatch
        for _ in 0..<6 where !(wall.exists && wall.isHittable) { app.swipeUp(velocity: .slow) }
        wall.tap()
        let front = app.descendants(matching: .any)["Mur vu de face"]
        for _ in 0..<5 where !(front.exists && front.isHittable) { app.swipeUp(velocity: .slow) }
        shot("72-mur-de-face"); XCTAssertTrue(isPainted(front))
        let map = app.descendants(matching: .any)["Relief du mur"]
        for _ in 0..<5 where !(map.exists && map.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue((map.value as? String)?.hasPrefix("bosse de 17 mm") == true, "\(map.value ?? "")")
        shot("68-mur"); XCTAssertTrue(isPainted(map))
        let ground = app.descendants(matching: .any)["Relief du sol"]
        for _ in 0..<6 where !(ground.exists && ground.isHittable) { app.swipeUp(velocity: .slow) }
        shot("69-sol"); XCTAssertTrue(isPainted(ground))
    }
    /// Une cloison poussée, une porte et une prise ajoutées : le plan gardé les contient, et tout s'annule.
    func testPlanCanBeEdited() {
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30))
        plan.tap()
        let edit = app.buttons["Modifier le plan"]
        for _ in 0..<4 where !(edit.exists && edit.isHittable) { app.swipeUp(velocity: .slow) }
        edit.tap()
        XCTAssertTrue(app.navigationBars["Modifier le plan"].waitForExistence(timeout: 30))
        let drawing = app.descendants(matching: .any)["Plan du niveau 1"].firstMatch
        XCTAssertTrue(drawing.waitForExistence(timeout: 20)); shot("90-modifier")
        app.buttons["Choisir"].tap()
        app.buttons["Salon"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mur 2, Salon'")).firstMatch.tap()
        let more = app.buttons["Agrandir la pièce de 10 centimètres"]
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        for _ in 0..<5 { more.tap() }
        XCTAssertEqual(drawing.value as? String, "Salon, 22,0 m². Chambre, 10,0 m²"); shot("91-mur-deplace")
        app.buttons["Annuler la retouche"].tap()
        XCTAssertEqual(drawing.value as? String, "Salon, 21,6 m². Chambre, 10,4 m²")
        app.buttons["Rétablir"].tap()
        app.buttons["Ajouter : porte"].tap()
        XCTAssertTrue(app.textFields["Depuis le coin gauche"].waitForExistence(timeout: 20)); shot("92-porte")
        app.buttons["Ajouter"].tap()
        app.buttons["Équipement"].tap()
        app.buttons["Prise"].tap()
        drawing.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["Hauteur du sol"].waitForExistence(timeout: 20)); shot("93-prise")
        app.buttons["Enregistrer"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 30))
        XCTAssertEqual(app.descendants(matching: .any)["Plan du niveau 1"].firstMatch.value as? String, "Salon, 22,0 m². Chambre, 10,0 m²"); shot("94-plan-modifie")
    }
    /// Une cloison coupe le salon en deux, un câble y passe, une note s'épingle, et le plan part vers Sweet Home 3D.
    func testPartitionCableAndNoteAreAdded() {
        let plan = app.staticTexts["Bâtiment d'essai"]
        XCTAssertTrue(plan.waitForExistence(timeout: 30))
        plan.tap()
        let edit = app.buttons["Modifier le plan"]
        for _ in 0..<4 where !(edit.exists && edit.isHittable) { app.swipeUp(velocity: .slow) }
        edit.tap()
        XCTAssertTrue(app.navigationBars["Modifier le plan"].waitForExistence(timeout: 30))
        let drawing = app.descendants(matching: .any)["Plan du niveau 1"].firstMatch
        XCTAssertTrue(drawing.waitForExistence(timeout: 20))
        // Le même cadrage que l'écran : deux pièces sur 8,10 × 4 m, comptées depuis le coin en haut à gauche.
        func touch(_ x: Double, _ y: Double) {
            let f = drawing.frame, k = min((f.width - 70) / 8.1, (f.height - 110) / 4)
            drawing.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: f.width / 2 + (x - 4.05) * k, dy: f.height / 2 + (y - 2) * k)).tap()
        }
        app.buttons["Ajouter"].tap()
        app.buttons["Cloison"].tap()
        XCTAssertTrue(app.buttons["Terminer"].waitForExistence(timeout: 20))
        touch(2.4, 0.05); touch(2.4, 3.95); shot("95-cloison-tracee")
        app.buttons["Terminer"].tap()
        XCTAssertTrue(app.buttons["Retirer cette cloison"].waitForExistence(timeout: 20), "la cloison n'est pas posée"); shot("95b-cloison")
        XCTAssertTrue((drawing.value as? String ?? "").contains("Salon 2"), drawing.value as? String ?? "")
        app.buttons["Ajouter"].tap()
        app.buttons["Câble ou tuyau"].tap()
        app.buttons["Électricité"].tap()
        XCTAssertTrue(app.buttons["Terminer"].waitForExistence(timeout: 20))
        touch(3, 3.6); touch(4.6, 3.6); touch(4.6, 1)
        app.buttons["Terminer"].tap()
        XCTAssertTrue(app.textFields["Hauteur du passage"].waitForExistence(timeout: 20), "le câble n'est pas posé"); shot("96-cable")
        app.buttons["Enregistrer"].tap()
        XCTAssertTrue(edit.waitForExistence(timeout: 30))
        let notes = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Notes et photos'")).firstMatch
        for _ in 0..<6 where !(notes.exists && notes.isHittable) { app.swipeUp(velocity: .slow) }
        notes.tap()
        XCTAssertTrue(app.navigationBars["Notes et photos"].waitForExistence(timeout: 20))
        app.descendants(matching: .any)["Plan du niveau 1"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)).tap()
        let title = app.textFields.firstMatch
        XCTAssertTrue(app.navigationBars["Nouvelle note"].waitForExistence(timeout: 20)); XCTAssertFalse(app.buttons["Garder"].isEnabled, "une note vide ne se garde pas")
        title.tap(); title.typeText("Fuite sous la fenêtre"); shot("97-note")
        app.buttons["Garder"].tap()
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Fuite sous la fenêtre'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20)); shot("97b-notes")
        row.tap()
        XCTAssertTrue(app.navigationBars["Note 1"].waitForExistence(timeout: 20))
        app.buttons["Fermer"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        let file = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sweet Home 3D'")).firstMatch
        for _ in 0..<8 where !(file.exists && file.isHittable) { app.swipeUp(velocity: .slow) }
        file.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 30), "le fichier Sweet Home 3D n'est pas écrit"); shot("98-sweet-home")
    }
    /// Le simulateur n'a pas de LiDAR : seules la présentation et la logique sont vérifiées, avec des points inventés.
    func testScanAndMeasureScreensOpen() {
        open("Scanner"); shot("69-scanner")
        button("Mesurer").tap()
        XCTAssertTrue(app.staticTexts["2,43 m"].waitForExistence(timeout: 30)); shot("70-mesure")
        app.buttons["Garder la mesure"].tap()
        let name = app.textFields["Nom, par exemple Porte d'entrée"]
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        name.typeText("Couloir")
        app.buttons["Garder"].tap()
        app.navigationBars.buttons.firstMatch.tap()
        open("Accueil")
        button("Mes mesures").tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Couloir'")).firstMatch.waitForExistence(timeout: 20)); shot("72-projets-mesure")
        open("Scanner")
        button("Bâtiment").tap()
        XCTAssertTrue(app.buttons["Pièce finie"].waitForExistence(timeout: 30)); shot("71-scan")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Scanner"].waitForExistence(timeout: 20))
    }

    /// Un scan quitté en route attend dans l'onglet Scanner, puis se termine.
    func testInterruptedScanWaitsAndResumes() {
        open("Scanner")
        button("Scan 3D libre").tap()
        XCTAssertTrue(app.buttons["Commencer"].waitForExistence(timeout: 30)); app.buttons["Commencer"].tap()
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '[1-9][0-9] photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 90), "aucune photo n'est gardée")
        app.buttons["Quitter"].tap()
        XCTAssertTrue(app.buttons["Continuer plus tard"].waitForExistence(timeout: 20)); sleep(1); shot("89-scan3d-quitter")
        app.buttons["Continuer plus tard"].tap()
        XCTAssertTrue(app.staticTexts["Scan interrompu"].waitForExistence(timeout: 20), "le scan quitté n'attend pas"); sleep(1); shot("89b-scan3d-interrompu")
        app.buttons["Reprendre ce scan"].tap()
        XCTAssertTrue(app.buttons["Reprendre"].waitForExistence(timeout: 30)); sleep(1); shot("89c-scan3d-repris")
        app.buttons["Reprendre"].tap()
        XCTAssertTrue(app.staticTexts["Sombre : pas encore vu. Clair : relevé. Avec le quadrillage : relevé avec précision."].waitForExistence(timeout: 90), "la suite ne retrouve pas sa place"); shot("89d-scan3d-place")
        app.buttons["Terminer"].tap()
        showScan()
        XCTAssertTrue(app.descendants(matching: .any)["Vue 3D du scan"].firstMatch.waitForExistence(timeout: 240), "le scan ne s'ouvre pas")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Scanner"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Scan interrompu"].exists)
    }

    /// Scan 3D libre : une pièce inventée passe par le vrai moteur, est gardée, regardée, mesurée, puis partagée.
    /// Visite à pied : elle montre quelque chose, avance, tourne, et se quitte.
    private func walk(_ name: String) {
        let pad = app.descendants(matching: .any)["Visite à pied"].firstMatch, step = app.buttons["Avancer d'un pas"]
        XCTAssertTrue(step.waitForExistence(timeout: 30), "la visite ne démarre pas")
        var isDrawn = false
        for _ in 0..<15 where !isDrawn { sleep(1); isDrawn = isPainted(pad) }
        shot(name); XCTAssertTrue(isDrawn, "la visite est vide")
        step.tap(); app.buttons["Tourner à gauche"].tap()
        pad.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)).tap()
        pad.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)).press(forDuration: 0.05, thenDragTo: pad.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.45)))
        sleep(2); shot(name + "-2"); XCTAssertTrue(isPainted(pad), "la visite se vide en marchant")
        app.buttons["Quitter la visite"].tap()
        XCTAssertTrue(step.waitForNonExistence(timeout: 20), "la visite ne se quitte pas")
    }

    func testFreeScanIsBuiltKeptAndMeasured() {
        open("Scanner")
        button("Scan 3D libre").tap()
        XCTAssertTrue(app.buttons["Commencer"].waitForExistence(timeout: 30))
        let noting = app.switches.matching(NSPredicate(format: "label BEGINSWITH 'Noter l'")).firstMatch
        XCTAssertTrue(noting.waitForExistence(timeout: 20)); XCTAssertEqual(noting.value as? String, "0", "l'endroit ne doit pas être noté sans demande")
        noting.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(noting.value as? String, "1"); shot("80-scan3d-pret")
        app.buttons["Commencer"].tap()
        XCTAssertTrue(app.buttons["Terminer"].waitForExistence(timeout: 30))
        let seen = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[1-9][0-9].* m² relevés'")).firstMatch
        XCTAssertTrue(seen.waitForExistence(timeout: 60), "la surface ne grandit pas")
        let photos = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES '[1-9][0-9] photos'")).firstMatch
        XCTAssertTrue(photos.waitForExistence(timeout: 60), "aucune photo n'est gardée")
        XCTAssertTrue(app.descendants(matching: .any)["Plan du scan"].waitForExistence(timeout: 20), "le plan du scan manque"); shot("81-scan3d-en-cours")
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Reprendre"].waitForExistence(timeout: 20))
        app.buttons["Terminer"].tap()
        showScan()
        let volume = app.descendants(matching: .any)["Vue 3D du scan"].firstMatch
        XCTAssertTrue(app.buttons["Toutes les cotes"].waitForExistence(timeout: 240), "le scan ne s'ouvre pas sur son plan 3D"); sleep(2); shot("81b-scan3d-ouvert")
        app.buttons["Scan"].firstMatch.tap()
        XCTAssertTrue(volume.waitForExistence(timeout: 60), "le scan ne s'ouvre pas")
        for look in ["Photos", "Couleurs", "Relief", "Points"] {
            app.buttons[look].tap()
            var isDrawn = false
            for _ in 0..<8 where !isDrawn { sleep(1); isDrawn = isPainted(volume) }
            shot("82-scan3d-\(look)"); XCTAssertTrue(isDrawn, look)
            guard look == "Photos" else { continue }
            app.buttons["Régler l'image"].tap()
            let light = app.sliders["Lumière"]
            XCTAssertTrue(light.waitForExistence(timeout: 15)); light.adjust(toNormalizedSliderPosition: 0.75); sleep(1); shot("82a-scan3d-reglage")
            app.buttons["OK"].firstMatch.tap(); XCTAssertTrue(light.waitForNonExistence(timeout: 15))
        }
        app.buttons["Fiabilité"].tap()
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Sûr' AND label CONTAINS '%'")).firstMatch.waitForExistence(timeout: 60), "le contrôle du scan manque")
        sleep(1); shot("82-scan3d-Fiabilité")
        app.buttons["Couleurs"].tap()
        app.buttons["Visiter"].firstMatch.tap()
        walk("82b-scan3d-visite")
        touch(volume, until: app.staticTexts["Touchez le second point"], "le premier point n'est pas pris")
        touch(volume, until: app.buttons["Garder"], "aucune longueur"); shot("83-scan3d-mesure")
        // Le mètre ruban : la question donne la longueur du scan, puis tout le scan suit.
        app.buttons["J'ai mesuré cette longueur"].tap()
        let tape = app.alerts["Longueur au mètre ruban"], said = tape.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Le scan donne'")).firstMatch
        XCTAssertTrue(said.waitForExistence(timeout: 20)); shot("83a-scan3d-metre")
        let digits = said.label.components(separatedBy: "Le scan donne ").last?.components(separatedBy: " m.").first ?? "", length = Double(digits.replacingOccurrences(of: ",", with: ".")) ?? 0
        XCTAssertGreaterThan(length, 0.1, digits)
        tape.textFields.firstMatch.typeText(String(format: "%.3f", length * 1.01).replacingOccurrences(of: ".", with: ","))
        tape.buttons["Régler le scan"].tap()
        if length >= 1 {
            let done = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'au mètre ruban : +'")).firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 240), "le scan n'est pas réglé"); shot("83a-scan3d-regle")
            app.buttons["Retirer"].tap()
            XCTAssertTrue(done.waitForNonExistence(timeout: 60)); XCTAssertTrue(volume.waitForExistence(timeout: 60))
        } else {
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'au moins 1 m'")).firstMatch.waitForExistence(timeout: 20)); app.alerts.buttons.firstMatch.tap()
        }
        // Le plan 3D de la pièce, avec ses murs et ses meubles.
        app.buttons["Plan 3D"].tap()
        XCTAssertTrue(app.buttons["Toutes les cotes"].waitForExistence(timeout: 30), "le scan n'a pas de plan 3D"); sleep(3); shot("83c-scan3d-plan")
        app.buttons["Toutes les cotes"].tap(); sleep(2); shot("83d-scan3d-plan-cotes")
        app.buttons["Scan"].firstMatch.tap(); XCTAssertTrue(volume.waitForExistence(timeout: 30))
        // Une surface : trois coins suffisent.
        XCTAssertFalse(app.buttons["Surface"].exists, "les mesures rares doivent être rangées")
        app.buttons["Options avancées"].tap()
        app.buttons["Surface"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Touchez chaque coin, dans l'ordre"].waitForExistence(timeout: 20))
        touch(volume, until: app.buttons["Garder"], "aucune surface"); shot("83b-scan3d-surface")
        app.buttons["Effacer"].tap()
        app.sliders["Hauteur de coupe"].adjust(toNormalizedSliderPosition: 0.4)
        sleep(1); shot("84-scan3d-coupe")
        // L'endroit noté pendant le scan se voit sur la photo aérienne.
        app.buttons["Plus"].tap()
        app.buttons["Endroit sur la carte"].tap()
        XCTAssertTrue(app.staticTexts["± 6 m, nord ± 12°"].waitForExistence(timeout: 30)); sleep(4); shot("84b-scan3d-endroit")
        app.buttons["Annuler"].tap()
        XCTAssertTrue(app.buttons["Partager"].waitForExistence(timeout: 20))
        app.buttons["Partager"].tap()
        let file = app.buttons.matching(NSPredicate(format: "label CONTAINS 'STL'")).firstMatch
        XCTAssertTrue(file.waitForExistence(timeout: 20)); shot("85-scan3d-formats")
        file.tap()
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 30), "la feuille de partage ne s'ouvre pas")
        // Touchée pendant qu'elle monte encore, la feuille d'iOS reste ouverte : l'essai recommence.
        // Selon la version, elle couvre tout l'écran et se ferme par sa croix, ou se ferme en touchant au-dessus.
        let cross = app.buttons.matching(NSPredicate(format: "identifier == 'header.closeButton' OR label IN {'Fermer', 'Close'}")).firstMatch
        for _ in 0..<5 where sheet.exists {
            if cross.exists, cross.isHittable { cross.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap() }
            _ = sheet.waitForNonExistence(timeout: 5)
        }
        XCTAssertFalse(sheet.exists, "la feuille de partage ne se ferme pas")

        // Retouche : la copie s'ajoute, l'original reste.
        app.buttons["Plus"].tap()
        app.buttons["Recadrer et nettoyer"].tap()
        let end = app.sliders["Fin"]
        XCTAssertTrue(end.waitForExistence(timeout: 20))
        end.adjust(toNormalizedSliderPosition: 0.6)
        app.buttons["Gomme"].tap()
        touch(app.descendants(matching: .any)["Vue 3D du scan"].firstMatch, until: app.buttons.matching(NSPredicate(format: "label == 'Annuler le dernier coup de gomme' AND isEnabled == true")).firstMatch, "la gomme n'efface rien")
        sleep(1); shot("86-scan3d-retouche")
        app.buttons["Garder une copie"].tap()
        XCTAssertTrue(app.buttons["Partager"].waitForExistence(timeout: 240))
        app.navigationBars.buttons.firstMatch.tap()
        open("Accueil")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '(retouché)'")).firstMatch.waitForExistence(timeout: 20)); shot("87-projets-scans")
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '(retouché)'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Photos"].waitForExistence(timeout: 30), "la copie a perdu ses photos"); sleep(2); shot("88-scan3d-copie-photos")

        // Une note épinglée sur le scan.
        app.buttons["Notes"].firstMatch.tap()
        app.buttons["Épingler une note"].tap()
        let copy = app.descendants(matching: .any)["Vue 3D du scan"].firstMatch
        XCTAssertTrue(app.buttons["Annuler"].waitForExistence(timeout: 20))
        touch(copy, until: app.navigationBars["Nouvelle note"], "la note ne s'épingle pas")
        app.textFields.firstMatch.tap(); app.textFields.firstMatch.typeText("Fissure")
        app.navigationBars.buttons["Garder"].tap()
        XCTAssertTrue(app.buttons["Notes (1)"].waitForExistence(timeout: 20)); sleep(1); shot("88b-scan3d-note")
        scanTools(copy)
        // Réunir la copie et l'original : deux points montrés sur chacun.
        app.buttons["Plus"].tap()
        app.buttons["Réunir avec un autre scan"].tap()
        XCTAssertTrue(app.navigationBars["Réunir deux scans"].waitForExistence(timeout: 20)); shot("89-reunir-choix")
        app.buttons.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch.tap()
        // L'app place les deux scans d'après les murs, ou demande deux points.
        let alone = app.buttons["Placer moi-même"], none = app.staticTexts["0 sur 2"]
        for _ in 0..<90 where !alone.exists && !none.exists { sleep(1) }
        if alone.exists { sleep(1); shot("89a-reunir-seul"); alone.tap() }
        XCTAssertTrue(none.waitForExistence(timeout: 30)); sleep(2)
        touch(copy, until: app.staticTexts["1 sur 2"], "le premier point n'est pas pris"); shot("89b-reunir-points")
    }

    /// Vues à l'échelle, relief, impression 3D et comparaison, depuis le menu d'un scan.
    private func scanTools(_ volume: XCUIElement) {
        func open(_ name: String, _ title: String) {
            app.buttons["Plus"].tap(); app.buttons[name].tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 30), "« \(title) » ne s'ouvre pas")
        }
        func close() { app.buttons["Fermer"].firstMatch.tap(); XCTAssertTrue(app.buttons["Plus"].waitForExistence(timeout: 20)) }
        open("Vues à l'échelle", "Vues à l'échelle")
        let top = app.descendants(matching: .any)["Vue Dessus"].firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 90)); sleep(2); shot("88c-vue-dessus"); XCTAssertTrue(isPainted(top), "la vue du dessus est vide")
        app.buttons["Face"].tap()
        let front = app.descendants(matching: .any)["Vue Face"].firstMatch
        XCTAssertTrue(front.waitForExistence(timeout: 30))
        app.sliders["Coupe"].adjust(toNormalizedSliderPosition: 0.5); sleep(3); shot("88d-vue-face"); XCTAssertTrue(isPainted(front), "la vue de face est vide")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH '1/' AND label CONTAINS 'feuille A'")).firstMatch.exists, "l'échelle manque")
        close()
        open("Volume et relief", "Volume et relief")
        XCTAssertTrue(app.buttons["Tout le scan"].waitForExistence(timeout: 60)); app.buttons["Tout le scan"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["Relief vu du dessus"].firstMatch.waitForExistence(timeout: 90), "aucun relief"); sleep(1); shot("88e-relief")
        close()
        open("Imprimer en 3D", "Imprimer en 3D")
        XCTAssertTrue(app.buttons["Préparer"].waitForExistence(timeout: 60)); shot("88f-impression")
        app.buttons["Préparer"].tap()
        XCTAssertTrue(app.buttons["Fichier 3MF"].waitForExistence(timeout: 180), "la maquette n'est pas prête")
        XCTAssertTrue(app.staticTexts["Volume fermé, sans aucun trou"].exists, "la maquette n'est pas fermée"); sleep(2); shot("88g-impression-prete"); XCTAssertTrue(isPainted(volume), "la maquette ne se voit pas")
        close()
        open("Comparer avec un autre scan", "Comparer deux scans")
        app.buttons.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch.tap()
        // L'app place les scans d'après les murs. Si elle hésite, elle demande deux points : les deux réponses sont bonnes.
        let answer = app.buttons["Différences"], ask = app.staticTexts["0 sur 2"]
        for _ in 0..<90 where !answer.exists && !ask.exists { sleep(1) }
        XCTAssertTrue(answer.exists || ask.exists, "la comparaison ne répond pas"); sleep(2); shot(answer.exists ? "88h-comparaison" : "88h-comparaison-points")
        close()
    }

    /// Le scan d'essai a des trous : on touche le modèle ici et là jusqu'à ce que l'écran réponde.
    private func touch(_ view: XCUIElement, until answer: XCUIElement, _ problem: String) {
        for (x, y) in [(0.42, 0.5), (0.6, 0.45), (0.5, 0.56), (0.36, 0.58), (0.66, 0.54), (0.3, 0.44), (0.56, 0.62), (0.44, 0.66), (0.2, 0.4), (0.7, 0.38)] where !answer.exists {
            view.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
            _ = answer.waitForExistence(timeout: 2)
        }
        XCTAssertTrue(answer.exists, problem)
    }

    func testMapPointIsPlacedAndEdited() {
        open("Carte")
        let add = app.buttons["Ajouter un point"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        shot("50-carte")
        add.tap()
        XCTAssertTrue(app.staticTexts["Touchez la carte pour poser le point"].waitForExistence(timeout: 20))
        app.maps.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)).tap()
        let name = app.textFields["Nom du point"]
        XCTAssertTrue(name.waitForExistence(timeout: 30), "toucher la carte doit poser le point")
        name.tap(); name.typeText("Cabane")
        app.buttons["Point de vue"].firstMatch.tap()
        shot("51-point")
        app.buttons["Enregistrer"].firstMatch.tap()
        app.buttons["Mes points et trajets"].tap()
        XCTAssertTrue(app.staticTexts["Cabane"].waitForExistence(timeout: 20)); shot("52-mes-points")
        app.buttons["Fermer"].firstMatch.tap()
        // Vue satellite, puis une vraie recherche : dépend du service d'Apple, donc capturée sans être exigée.
        app.buttons["Vue de la carte"].tap()
        app.buttons["Satellite et rues"].firstMatch.tap()
        let field = app.searchFields.firstMatch
        field.tap(); field.typeText("Place du Capitole Toulouse\n")
        _ = app.buttons["Itinéraire"].waitForExistence(timeout: 20)
        sleep(3); shot("53-recherche")
    }
}
