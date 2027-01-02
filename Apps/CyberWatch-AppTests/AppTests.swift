import Atlas
import AVFoundation
import BluetoothAnalyzer
import CyberCore
@testable import CyberWatch
import Database
import ModelIO
import PDFKit
import SceneKit
import Survey
import WatchBridge
import SensorKit
import SwiftData
import XCTest

/// Tests hébergés par l'app : composition, rendu et parcours transverses.
@MainActor
final class AppTests: XCTestCase {
    private func app() throws -> AppModel { try AppModel(container: CyberDatabase.container(inMemory: true), testing: true) }

    func testWatchOutingsJoinTheMapOnce() throws {
        let m = try app().map, d = Date(timeIntervalSince1970: 0)
        var t = Track(name: "Marche")
        t.add(GeoPoint(latitude: 43.6, longitude: 1.44), altitude: 100, accuracy: 5, at: d)
        m.receive(try JSONEncoder().encode(t))
        XCTAssertTrue(m.atlas.tracks.isEmpty, "un point seul n'est pas un trajet")
        t.add(GeoPoint(latitude: 43.601, longitude: 1.44), altitude: 100, accuracy: 5, at: d + 60)
        let file = try JSONEncoder().encode(t)
        m.receive(file); m.receive(file); m.receive(Data("abîmé".utf8))
        XCTAssertEqual(m.atlas.tracks, [t])
        m.show(t); XCTAssertEqual(m.shown?.id, t.id)
        m.delete(t); XCTAssertNil(m.shown); XCTAssertTrue(m.atlas.tracks.isEmpty)
    }
    func testMapPointsReachTheWatch() throws {
        let a = try app(), m = a.map
        m.beginPlacing()
        m.drop(at: .init(latitude: 43.6, longitude: 1.44))
        guard case .edit(var p, isNew: true)? = m.sheet else { return XCTFail("un nouveau point s'édite") }
        p.name = "  "; p.icon = .car
        m.store(p)
        XCTAssertEqual(m.atlas.places.map(\.name), ["Voiture"], "sans nom, l'icône sert de nom")
        m.beginPlacing(m.atlas.places[0]); m.drop(at: .init(latitude: 44, longitude: 2))
        XCTAssertEqual(m.atlas.places.count, 1, "déplacé, pas dupliqué")
        m.sendToWatch(MapSpot(m.atlas.places[0]))
        guard case .snapshot(let s)? = a.watch.handle(WatchMessage(.action(.refresh)))?.payload else { return XCTFail() }
        XCTAssertEqual(s.places.first?.latitude, 44); XCTAssertEqual(s.destination?.name, "Voiture")
        m.delete(m.atlas.places[0])
        XCTAssertTrue(m.watchPlaces.isEmpty)
    }
    // MARK: Scan 3D

    /// Une couleur relevée doit s'afficher telle quelle, et la coupe doit vraiment cacher le haut.
    func testScanKeepsItsColoursAndTheCutHidesTheTop() throws {
        var s = Skin()
        // Deux carrés face à la caméra, l'un au-dessus de l'autre.
        for (i, colour) in [SIMD4<UInt8>(128, 64, 200, 255), SIMD4(30, 180, 90, 255)].enumerated() {
            let y = Float(i), n = UInt32(s.positions.count)
            s.positions += [F3(0, y, 0), F3(1, y, 0), F3(1, y + 1, 0), F3(0, y + 1, 0)]
            s.normals += Array(repeating: F3(0, 0, 1), count: 4); s.colours += Array(repeating: colour, count: 4)
            s.triangles += [n, n + 1, n + 2, n, n + 2, n + 3]
        }
        let gpu = try XCTUnwrap(MTLCreateSystemDefaultDevice()), scene = SCNScene(), camera = SCNNode(), r = SCNRenderer(device: gpu)
        camera.camera = SCNCamera(); camera.camera?.usesOrthographicProjection = true; camera.camera?.orthographicScale = 1
        camera.position = SCNVector3(0.5, 1, 3)
        scene.background.contents = UIColor.black
        scene.rootNode.addChildNode(camera)
        r.scene = scene; r.pointOfView = camera; r.autoenablesDefaultLighting = true
        func pixels(_ look: SkinScene.Look, cut: Float) throws -> [[Int]] {
            let g = SkinScene.form(s, look), n = SCNNode(geometry: g)
            if let m = g.firstMaterial { SkinScene.limit(m, F3(-9, -9, -9), F3(9, cut, 9)) }
            scene.rootNode.addChildNode(n)
            defer { n.removeFromParentNode() }
            let image = try XCTUnwrap(r.snapshot(atTime: 0, with: CGSize(width: 64, height: 64), antialiasingMode: .none).cgImage)
            var p = [UInt8](repeating: 0, count: 64 * 64 * 4)
            p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64)) }
            return [48, 16].map { row in (0..<3).map { Int(p[(row * 64 + 32) * 4 + $0]) } }
        }
        let whole = try pixels(.colours, cut: 9), half = try pixels(.colours, cut: 1), relief = try pixels(.relief, cut: 9)
        for (seen, asked) in zip(whole, [[128, 64, 200], [30, 180, 90]]) { for (a, b) in zip(seen, asked) { XCTAssertEqual(a, b, accuracy: 6, "\(whole)") } }
        XCTAssertEqual(half[0], whole[0], "\(half)"); XCTAssertLessThan(half[1].max() ?? 255, 8, "la moitié haute doit être cachée")
        XCTAssertGreaterThan(relief[0][0], 40, "\(relief)")
    }
    /// Une pièce inventée passe par le moteur, le disque et la vue. L'image d'aperçu montre le sol rouge et les murs verts.
    func testScanIsKeptAndShown() async throws {
        let a = try app(), v = Volume(voxel: 0.05), room = ExampleRoom()
        for i in 0..<ExampleRoom.count { v.add(room.frame(i)) }
        let s = v.skin().cleaned(), c = Capture(name: "Pièce", skin: s, voxel: 0.05), image = SkinScene.image(s, side: 320)
        let shown = XCTAttachment(image: image)
        shown.name = "scan3d.png"; shown.lifetime = .keepAlways
        add(shown)
        var p = [UInt8](repeating: 0, count: 32 * 32 * 4)
        let source = try XCTUnwrap(image.cgImage)
        p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(source, in: CGRect(x: 0, y: 0, width: 32, height: 32)) }
        let dots = stride(from: 0, to: p.count, by: 4).map { (Int(p[$0]), Int(p[$0 + 1]), Int(p[$0 + 2])) }
        XCTAssertGreaterThan(dots.count { $0.0 > 150 && $0.1 < 100 }, 30, "le sol rouge manque"); XCTAssertGreaterThan(dots.count { $0.1 > 130 && $0.0 < 110 }, 30, "les murs verts manquent")
        let isKept = await a.survey.store(c, s, thumbnail: SkinScene.thumbnail(s))
        XCTAssertTrue(isKept); XCTAssertNotNil(UIImage(contentsOfFile: a.survey.archive.thumbnail(c.id).path))
        a.survey.renameCapture(c.id, to: " Salon "); XCTAssertEqual(a.survey.captures.map(\.name), ["Salon"])
        let view = SkinScene()
        await view.load(a.survey.archive, c)
        XCTAssertTrue(view.isReady, view.problem ?? "")
        // Recadrer ne touche pas à l'original.
        XCTAssertFalse(view.isEdited)
        view.high[1] = 0.5
        let low = await view.edited()
        XCTAssertTrue(view.isEdited); XCTAssertFalse(low.isEmpty)
        XCTAssertEqual(Double(low.bounds.max.y - low.bounds.min.y), c.size.y / 2, accuracy: 0.1); XCTAssertEqual(try a.survey.archive.loadSkin(c.id), s)
        a.survey.deleteCapture(c.id); XCTAssertTrue(a.survey.captures.isEmpty)
    }

    /// Les photos d'un tour complet deviennent une visite, gardée avec le scan puis rouverte sans calcul.
    func testTourIsMadeOnceAndShown() async throws {
        let a = try app(), v = Volume(voxel: 0.04), room = ExampleRoom()
        for i in 0..<ExampleRoom.count { v.add(room.frame(i)) }
        let s = v.skin().cleaned(), c = Capture(name: "Pièce", skin: s, voxel: 0.04), archive = a.survey.archive
        let isKept = await a.survey.store(c, s, thumbnail: nil)
        XCTAssertTrue(isKept)
        var shots: [(view: Viewpoint, rgb: [UInt8])] = []
        for eye in [V3(0.7, 1.3, 0.7), V3(2.2, 1.3, 1.9)] {
            for tilt in [-1.1, -0.55, 0, 0.55, 1.1] {
                for k in 0..<9 { shots.append(room.photo(from: eye, yaw: Double(k) * 2 * Double.pi / 9, pitch: tilt, width: 320, height: 240)) }
            }
        }
        var files: [URL] = []
        for (i, p) in shots.enumerated() {
            let u = URL.temporaryDirectory.appending(path: "tour-\(i).jpg")
            try XCTUnwrap(Pixels.jpeg(p.rgb, p.view.width, p.view.height)).write(to: u)
            files.append(u)
        }
        try archive.take(photos: files, shots.map(\.view), for: c.id)
        let m = TourModel()
        await m.open(a.survey, c, width: 1024)
        XCTAssertEqual(m.state, .ready)
        let t = try XCTUnwrap(m.tour), first = try XCTUnwrap(t.stations.first)
        XCTAssertGreaterThan(first.share, 0.9); XCTAssertEqual(t.stations.count, 2)
        let eyes = SCNRenderer(device: nil)
        eyes.scene = m.view.scene; eyes.pointOfView = m.view.pointOfView
        func look() -> UIImage { eyes.snapshot(atTime: 0, with: CGSize(width: 440, height: 800), antialiasingMode: .none) }
        let shown = look()
        m.step(1)
        for _ in 0..<50 where m.here != 1 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(m.here, 1, "on ne passe pas au deuxième endroit")
        m.view.scene?.rootNode.enumerateChildNodes { n, _ in n.removeAllAnimations() }
        let after = look(), pano = try XCTUnwrap(UIImage(contentsOfFile: archive.panorama(c.id, .scanned, 0).path))
        for (n, i) in [("visite-360", shown), ("visite-360-ensuite", after), ("visite-360-a-plat", pano)] {
            let x = XCTAttachment(image: i)
            x.name = n + ".png"; x.lifetime = .keepAlways
            add(x)
        }
        // Droit devant, à hauteur d'yeux : un mur vert, pas du noir.
        let pixels = try XCTUnwrap(shown.cgImage.flatMap { Pixels.read($0) })
        var green = 0
        for k in stride(from: 0, to: pixels.rgb.count, by: 3) where pixels.rgb[k + 1] > 120 && pixels.rgb[k] < 110 { green += 1 }
        XCTAssertGreaterThan(green, pixels.rgb.count / 3 / 10, "la visite ne montre pas les murs")
        XCTAssertGreaterThan(pixels.width, 400)
        let before = m.yaw
        m.turn(left: 1)
        XCTAssertNotEqual(m.yaw, before)
        XCTAssertEqual(archive.tour(c.id), t, "la visite n'est pas gardée")
        // Une photo floutée après coup : la visite qui montrait l'ancienne disparaît.
        try archive.replace(photo: 0, of: c.id, with: Data(contentsOf: archive.photo(c.id, 0)))
        XCTAssertNil(archive.tour(c.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: archive.panorama(c.id, .scanned, 0).path))
        a.survey.deleteCapture(c.id)
    }

    /// GitHub simulé : retient ce qu'on lui envoie.
    private actor FakeGitHub: HTTPClient {
        let isPrivate: Bool
        private(set) var puts: [String] = []
        init(isPrivate: Bool) { self.isPrivate = isPrivate }
        func get(_ r: HTTPRequest) async throws -> Data {
            if r.method == "PUT" { puts.append(r.url.lastPathComponent) }
            return Data(#"{"private":\#(isPrivate)}"#.utf8)
        }
    }
    /// Le scan part tout seul, une seule fois, et jamais vers un dépôt public.
    func testScansAreSentToAPrivateRepositoryOnly() async throws {
        let a = try app(), v = Volume(voxel: 0.08)
        for i in 0..<12 { v.add(ExampleRoom().frame(i)) }
        let s = v.skin(), c = Capture(name: "Chez moi", skin: s, voxel: 0.08)
        let isKept = await a.survey.store(c, s, thumbnail: nil)
        XCTAssertTrue(isKept)
        let open = Outbox(a.survey, http: FakeGitHub(isPrivate: false), testing: true), refused = await open.turnOn("moi/scans", key: "essai_1")
        XCTAssertFalse(refused); XCTAssertFalse(open.isOn); XCTAssertNotNil(open.problem)

        let hub = FakeGitHub(isPrivate: true), box = Outbox(a.survey, http: hub, testing: true)
        let note = ScanNote(app: "essai", system: "26", seconds: 3, finish: "room", isHot: false)
        box.add(c, note, picture: nil)
        XCTAssertEqual(box.count, 0, "éteint, rien ne part")
        let isOn = await box.turnOn(" https://github.com/moi/scans ", key: "essai_1\n")
        XCTAssertTrue(isOn, box.problem ?? ""); XCTAssertEqual(box.repository, "moi/scans"); XCTAssertEqual(box.others, 1)
        box.add(c, note, picture: Data([1, 2, 3]))
        for _ in 0..<100 where box.isSending { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNil(box.problem); XCTAssertEqual(box.count, 0); XCTAssertEqual(box.others, 0); XCTAssertNotNil(box.lastSent)
        let names = await hub.puts
        XCTAssertEqual(names.count, 3, "\(names)"); XCTAssertTrue(names[0].hasSuffix(".ply")); XCTAssertTrue(names[1].hasSuffix("-maquette.png")); XCTAssertTrue(names[2].hasSuffix(".json"))
        XCTAssertFalse(names.contains { $0.contains("Chez") }, "le nom du scan ne sort pas")
        box.turnOff()
        XCTAssertFalse(box.isOn)
    }

    /// Un scan coupé au milieu reprend dans un nouvel écran, alors que le téléphone se repère cinq centimètres à côté.
    func testInterruptedScanResumesInPlace() async throws {
        executionTimeAllowance = 480
        let a = try app(), first = FreeScanModel(a.survey)
        func wait(_ what: String, _ done: () -> Bool) async throws { for _ in 0..<1500 where !done() { try await Task.sleep(for: .milliseconds(100)) }; XCTAssertTrue(done(), what) }
        first.keepsPhotos = true
        XCTAssertFalse(a.survey.finder.isOn, "l'endroit n'est noté que sur demande")
        a.survey.finder.isOn = true
        await first.appear(); await first.start()
        // La maquette se refait une fois par seconde au plus : selon la machine, elle suit les photos de plus ou moins loin.
        try await wait("le scan n'avance pas") { first.photos >= 20 && (first.room?.share ?? 0) > 0.3 }
        first.pause(); await first.save(); first.disappear()
        let kept = try XCTUnwrap(a.survey.draft), before = first.area
        XCTAssertGreaterThan(before, 5); XCTAssertEqual(kept.views.count, first.photos); XCTAssertEqual(kept.place, .example); XCTAssertNotNil(first.map)
        // La maquette en direct : le fauteuil reconnu, et ce qui n'a pas encore été vu.
        let live = try XCTUnwrap(first.room)
        XCTAssertEqual(live.items, [.chair]); XCTAssertGreaterThan(try XCTUnwrap(live.share), 0.3)
        // Comme après une fermeture de l'app : seul le disque compte.
        let next = FreeScanModel(a.survey, resuming: try XCTUnwrap(a.survey.archive.draft()))
        await next.appear()
        XCTAssertNil(next.problem); XCTAssertEqual(next.phase, .paused); XCTAssertTrue(next.isPlacing)
        XCTAssertGreaterThan(next.area, before * 0.95); XCTAssertEqual(next.photos, kept.views.count)
        await next.start()
        try await wait("la suite ne retrouve pas sa place") { !next.isPlacing }
        try await wait("la suite ne s'ajoute pas") { next.photos >= kept.views.count + 8 }
        await next.finish()
        let c = try XCTUnwrap(next.finished.flatMap(a.survey.capture))
        // Mal placée, la suite épaissirait les murs de cinq centimètres.
        for (seen, real) in [(c.size.x, 3.0), (c.size.y, 2.4), (c.size.z, 2.6)] { XCTAssertEqual(seen, real, accuracy: 0.035) }
        XCTAssertNil(a.survey.draft); XCTAssertNil(a.survey.archive.draft()); XCTAssertEqual(a.survey.archive.viewpoints(c.id).count, next.photos); XCTAssertTrue(a.survey.archive.hasPainting(c.id))

        // L'endroit suit la surface, tournée sur ses murs, et s'oublie.
        let there = try XCTUnwrap(c.place)
        XCTAssertEqual(there, Georeference.example.turned(Double(c.turn ?? 0))); XCTAssertEqual(try a.survey.archive.loadCaptures().first?.place, there)
        // Réglé au mètre ruban : les images du trajet ont servi puis disparu, la taille suit, et tout se retire.
        await a.survey.straighten(c)
        XCTAssertFalse(a.survey.archive.awaitsStraight(c.id))
        let isRuled = await a.survey.rule(c.id, measured: 3.03, [V3(0, 1.2, 1.3), V3(3, 1.2, 1.3)], .distance), ruled = try XCTUnwrap(a.survey.capture(c.id))
        XCTAssertTrue(isRuled); XCTAssertEqual(ruled.factor, 1.01, accuracy: 0.004); XCTAssertEqual(ruled.realSize.x, 3.03, accuracy: 0.035); XCTAssertTrue(a.survey.archive.hasPainting(c.id, ruled.shape))
        let isUndone = await a.survey.unrule(c.id)
        XCTAssertTrue(isUndone); XCTAssertEqual(a.survey.capture(c.id), c)

        // Complété un autre jour, puis abandonné : l'original ne change pas. Sans caméra, ARKit ne donne aucun repère : un faux fichier en tient lieu.
        XCTAssertFalse(a.survey.archive.canExtend(c.id))
        try Data([1]).write(to: a.survey.archive.skin(c.id).deletingLastPathComponent().appending(path: "reperes.bin"))
        let more = await a.survey.extend(c), again = FreeScanModel(a.survey, resuming: try XCTUnwrap(more))
        await again.appear()
        XCTAssertTrue(again.isCompletion); XCTAssertGreaterThan(again.area, before); XCTAssertEqual(more?.place?.heading ?? 0, 30, accuracy: 0.01)
        again.abandon()
        try await wait("le brouillon n'est pas effacé") { a.survey.draft == nil }
        XCTAssertEqual(try a.survey.archive.loadSkin(c.id).positions.count, c.points)
        a.survey.setPlace(c.id, nil)
        XCTAssertNil(a.survey.capture(c.id)?.place); XCTAssertNil(try a.survey.archive.loadCaptures().first?.place)
    }

    /// Des photos JPEG passent par le recalage, le placage, le disque et la vue ; le fichier de réalité augmentée est relu par les outils d'Apple.
    func testPhotosDressTheScan() async throws {
        let a = try app(), v = Volume(voxel: 0.04), room = ExampleRoom()
        for i in 0..<ExampleRoom.count { v.add(room.frame(i, noise: 0)) }
        let s = v.skin().cleaned(), c = Capture(name: "Pièce", skin: s, voxel: 0.04), album = PhotoAlbum(a.survey.archive)
        try a.survey.archive.startDraft()
        for i in 0..<ExampleRoom.count { let n = await album.add(room.photo(i)); XCTAssertEqual(n, i + 1) }
        let isKept = await a.survey.store(c, s, thumbnail: nil), views = await album.views, archive = a.survey.archive
        XCTAssertTrue(isKept)
        await a.survey.close(into: c, views: views)
        await a.survey.dress(c, s)
        XCTAssertNil(a.services.message); XCTAssertTrue(archive.hasPainting(c.id)); XCTAssertNotNil(UIImage(contentsOfFile: archive.thumbnail(c.id).path))
        let d = try await SurveyModel.painting(archive, c), p = d.painting, images = d.images, auto = d.finish
        XCTAssertGreaterThan(p.covered, 0.6); XCTAssertEqual(images.count, p.pages.count)
        let shown = XCTAttachment(image: SkinScene.image(p, images, auto, side: 640))
        shown.name = "scan3d-photos.png"; shown.lifetime = .keepAlways
        add(shown)
        // Une page relue vaut la page écrite : le sol peint reste rouge.
        let page = try XCTUnwrap(Pixels.read(archive.photo(c.id, 0)))
        XCTAssertEqual(page.width, 480); XCTAssertEqual(page.rgb.count, 480 * 360 * 3)
        let truth = room.photo(0).rgb, gap = zip(page.rgb, truth).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / truth.count
        XCTAssertLessThan(gap, 6, "les couleurs ont changé en passant par le JPEG")

        let view = SkinScene()
        await view.load(archive, c)
        XCTAssertTrue(view.hasPhotos); XCTAssertEqual(view.look, .photos); XCTAssertEqual(view.looks, [.photos, .colours, .relief, .points, .trust])
        // Pose interrompue : le scan s'ouvre quand même, et les photos se posent ensuite.
        let folder = archive.photo(c.id, 0).deletingLastPathComponent()
        try FileManager.default.removeItem(at: folder.appending(path: "habillage.bin"))
        let again = SkinScene()
        await again.load(archive, c)
        XCTAssertTrue(again.isReady); XCTAssertTrue(again.awaitsPhotos); XCTAssertEqual(again.look, .colours)
        await again.pose(a.survey, c)
        XCTAssertTrue(again.hasPhotos); XCTAssertFalse(again.awaitsPhotos); XCTAssertEqual(again.look, .photos); XCTAssertNil(a.services.message)
        for f in PhotoFormat.allCases {
            let e = await a.survey.export(c, f), file = try XCTUnwrap(e)
            XCTAssertGreaterThan(try Data(contentsOf: file.url).count, 10_000, f.title)
            if f == .usdz {
                let m = MDLAsset(url: file.url), faces = (m.childObjects(of: MDLMesh.self) as? [MDLMesh] ?? []).flatMap { $0.submeshes as? [MDLSubmesh] ?? [] }.reduce(0) { $0 + $1.indexCount / 3 }
                XCTAssertEqual(faces, p.triangles.count / 3, "les outils d'Apple ne relisent pas toutes les faces")
                let scene = try SCNScene(url: file.url)
                var materials: [SCNMaterial] = []
                scene.rootNode.enumerateHierarchy { n, _ in materials += n.geometry?.materials ?? [] }
                XCTAssertFalse(materials.isEmpty)
            }
            try? FileManager.default.removeItem(at: file.url)
        }
        // La copie retouchée garde ses photos.
        let half = s.cropped(low: F3(repeating: -9), high: F3(9, 1.2, 9)), copy = Capture(name: "Copie", skin: half, voxel: 0.04), isCopied = await a.survey.store(copy, half, thumbnail: nil)
        XCTAssertTrue(isCopied)
        await a.survey.dress(copy, half, from: c, before: s)
        XCTAssertNil(a.services.message); XCTAssertTrue(archive.hasPainting(copy.id)); XCTAssertGreaterThan(try archive.painting(copy.id).painting.covered, 0.6)
    }

    // MARK: Plan 3D

    /// Rendu hors écran : le bâtiment doit être dans le champ de la caméra, avec ses murs et ses fenêtres.
    /// Tirer un mur au doigt, reculer d'une étape, y revenir : chaque glissement compte pour une seule retouche.
    func testPlanIsEditedByFinger() throws {
        let plan = FloorPlan.example, m = PlanEditModel(plan), salon = m.plan.rooms[0], wall = try XCTUnwrap(m.plan.walls(of: salon.id).max { $0.start.x + $0.end.x < $1.start.x + $1.end.x }), start = (wall.start + wall.end) / 2 + V2(0, 1.2)
        m.touch(start, storey: 0, reach: 0.05)
        XCTAssertEqual(m.choice, .wall(wall.id))
        XCTAssertFalse(m.grab(salon.center, storey: 0, reach: 0.05), "loin du mur, c'est la vue qui bouge")
        XCTAssertTrue(m.grab(start, storey: 0, reach: 0.05))
        for x in stride(from: 0.02, through: 0.5, by: 0.02) { m.pull(to: start + V2(x, 0)) }
        m.release()
        XCTAssertEqual(m.plan.rooms[0].area, 22, accuracy: 0.05); XCTAssertEqual(m.plan.rooms[1].area, 10, accuracy: 0.05)
        // Trop loin : le mur s'arrête au dernier endroit possible, avec une explication.
        XCTAssertTrue(m.grab(start + V2(0.5, 0), storey: 0, reach: 0.05))
        m.pull(to: start + V2(0.7, 0)); m.pull(to: start + V2(9, 0)); XCTAssertNotNil(m.problem)
        m.release()
        XCTAssertEqual(m.plan.rooms[0].area, 22.8, accuracy: 0.05)
        m.undo(); XCTAssertEqual(m.plan.rooms[0].area, 22, accuracy: 0.05)
        m.undo(); XCTAssertEqual(m.plan, plan); XCTAssertFalse(m.isChanged); XCTAssertFalse(m.canUndo)
        m.redo(); XCTAssertEqual(m.plan.rooms[0].area, 22, accuracy: 0.05)

        // Un équipement posé, glissé, effacé.
        m.adding = .socket
        m.touch(salon.center, storey: 0, reach: 0.05)
        guard case .fixture(let id) = m.choice else { return XCTFail("la prise n'est pas choisie") }
        let at = try XCTUnwrap(m.plan.fixtures.first).position
        XCTAssertTrue(m.grab(at, storey: 0, reach: 0.05)); m.pull(to: at + V2(0.4, 0.4)); m.release()
        XCTAssertGreaterThan(abs(try XCTUnwrap(m.plan.fixtures.first).position.x - at.x) + abs(try XCTUnwrap(m.plan.fixtures.first).position.y - at.y), 0.3)
        m.undo(); XCTAssertEqual(m.plan.fixtures.first?.id, id)
        m.undo(); XCTAssertTrue(m.plan.fixtures.isEmpty); XCTAssertNil(m.choice)
        m.adding = .light
        m.touch(V2(-5, -5), storey: 0, reach: 0.05)
        XCTAssertNotNil(m.problem); XCTAssertNil(m.choice)
    }

    /// Tout part dans un fichier et revient sur un iPhone vide ; une deuxième fois, rien n'est doublé.
    func testLibraryIsSavedAndRestored() async throws {
        let old = try app(), new = try app(), file = URL.temporaryDirectory.appending(path: "essai-\(UUID()).zip")
        defer { try? FileManager.default.removeItem(at: file) }
        old.map.store(Place(name: "Départ", point: GeoPoint(latitude: 48, longitude: 2)))
        let own = Set(new.survey.buildings.map(\.id)), plan = try XCTUnwrap(old.survey.buildings.first)
        try await old.backup(to: file)
        let first = try await new.restore(from: file)
        XCTAssertEqual(first, "Retrouvé : 1 plan, 1 point ou trajet.")
        XCTAssertEqual(Set(new.survey.buildings.map(\.id)), own.union([plan.id])); XCTAssertEqual(new.map.atlas.places.map(\.name), ["Départ"])
        let second = try await new.restore(from: file)
        XCTAssertEqual(second, "Rien à ajouter : tout est déjà sur cet iPhone.")
    }

    func testSceneShowsTheBuilding() async throws {
        let gpu = try XCTUnwrap(MTLCreateSystemDefaultDevice()), house = HouseModel(), r = SCNRenderer(device: gpu)
        house.view.frame = CGRect(x: 0, y: 0, width: 480, height: 340)
        for (name, plan, above) in [("appartement.png", FloorPlan.home, false), ("appartement-dessus.png", FloorPlan.home, true), ("volume.png", FloorPlan.example, false)] {
            await house.show(plan, storey: nil)
            house.aim(fromAbove: above, animated: false)
            r.scene = house.view.scene; r.pointOfView = house.view.pointOfView
            let large = XCTAttachment(image: r.snapshot(atTime: 0, with: CGSize(width: 1440, height: 1020), antialiasingMode: .multisampling4X))
            large.name = name; large.lifetime = .keepAlways
            add(large)
        }
        let image = r.snapshot(atTime: 0, with: CGSize(width: 480, height: 340), antialiasingMode: .none)
        let w = 48, h = 34, source = try XCTUnwrap(image.cgImage)
        var p = [UInt8](repeating: 0, count: w * h * 4)
        p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h)) }
        let corner = Array(p[0..<4]), drawn = stride(from: 0, to: p.count, by: 4).filter { i in (0..<4).contains { abs(Int(p[i + $0]) - Int(corner[$0])) > 24 } }.count
        XCTAssertGreaterThan(drawn, w * h / 8, "le bâtiment n'apparaît pas")
        XCTAssertLessThan(drawn, w * h * 9 / 10, "le bâtiment déborde du cadre")
    }
    func testPlanPDFHasOnePagePerFloorThenTheTable() throws {
        let b = Building(name: "Maison", plan: .example), pdf = try XCTUnwrap(PDFDocument(data: PlanDrawing.pdf(b)))
        XCTAssertGreaterThan(pdf.pageCount, 3)
        let pages = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }
        // Texte vectoriel : cherchable, et net à toute taille.
        XCTAssertTrue(pages[0].contains("Salon") && pages[0].contains("5,00") && pages[0].contains("Échelle 1:50"), pages[0])
        XCTAssertTrue(pages[1].contains("Niveau 2"), pages[1])
        XCTAssertTrue(pages[2].contains("44,0 m²") && pages[2].contains("Mur 4") && pages[2].contains("0,90 m × 2,04 m"), pages[2])
        XCTAssertTrue(pages.dropFirst(2).contains { $0.contains("Portes et fenêtres") && $0.contains("P1") }, "le tableau des ouvertures manque")
        // La porte est sur le deuxième mur du salon, donc sur la première de ces pages.
        let fronts = pages.filter { $0.contains("Murs vus de face") }, door = fronts.first ?? ""
        XCTAssertEqual(fronts.count, 3); XCTAssertTrue(door.contains("Mur 2, Salon") && door.contains("0,90 × 2,04"), door.replacingOccurrences(of: "\n", with: " | "))
        // À 1:50, un mètre mesure 2 cm sur le papier.
        XCTAssertEqual(PlanDrawing.perMetre(scale: 50) / 72 * 2.54, 2, accuracy: 1e-9)
        let a = XCTAttachment(data: PlanDrawing.pdf(b), uniformTypeIdentifier: "com.adobe.pdf")
        a.name = "plan.pdf"; a.lifetime = .keepAlways
        add(a)
    }
    /// Dossier complet : couverture au nom de la personne, meubles, mesures gardées et estimation, en plus du plan habituel.
    func testReportHasACoverTheItemsAndTheQuote() async throws {
        var b = Building(name: "Appartement témoin", plan: .home), q = Quote(lines: [.init(title: "Peinture des murs", unit: .walls, price: 25), .init(title: "Déplacement", unit: .fixed, price: 80)])
        q.tax = 10
        b.quote = q; b.rulers = [KeptRuler(name: "Niche du salon", ruler: Ruler([V3(0, 0, 0), V3(1.234, 0, 0)], isClosed: false), storey: nil),
                    KeptRuler(name: "Fissure du mur", ruler: Ruler([V3(0, 1, 0), V3(0.87, 1, 0)], isClosed: false), storey: nil, damage: .crack)]
        let cover = await Dollhouse.picture(b.plan, size: CGSize(width: 1569, height: 960))
        XCTAssertNotNil(cover)
        let logo = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 100)).image { _ in UIColor.darkGray.setFill(); UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: 300, height: 100), cornerRadius: 20).fill() }
        let r = Report(cover: cover, hasCover: true, hasItems: true, hasFronts: false, hasNotes: true, hasQuote: true, head: Letterhead(name: "Atelier Dupont", contact: "1 rue de l'Exemple, 75000 Paris"), logo: logo), data = PlanDrawing.pdf(b, report: r)
        let pdf = try XCTUnwrap(PDFDocument(data: data)), pages = (0..<pdf.pageCount).map { pdf.page(at: $0)?.string ?? "" }, all = pages.joined(separator: "\n"), t = q.totals(b.plan)
        XCTAssertTrue(pages[0].contains("Atelier Dupont") && pages[0].contains("Appartement témoin") && pages[0].contains(Units.squareMetres(b.plan.area)), pages[0])
        XCTAssertTrue(pages[1].contains("Échelle 1:"), pages[1])
        XCTAssertTrue(all.contains("Meubles et équipements") && all.contains("Niche du salon") && all.contains("1,23 m"))
        XCTAssertTrue(all.contains("Dégâts relevés") && all.contains("Fissure du mur") && all.contains("0,87 m"))
        XCTAssertFalse(all.contains("Murs vus de face"), "la partie décochée est restée")
        XCTAssertTrue(pages.last?.contains("Estimation de travaux") == true && pages.last?.contains("Peinture des murs") == true, pages.last ?? "")
        // Les espaces insécables ne se lisent pas pareil d'un système à l'autre.
        func bare(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        XCTAssertTrue(bare(pages.last ?? "").contains(bare(Units.euros(t.all))), "\(Units.euros(t.all)) manque : \(pages.last ?? "")")
        let a = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        a.name = "dossier.pdf"; a.lifetime = .keepAlways
        add(a)
    }
    /// Vidéo de la maquette : un vrai fichier, à la bonne taille et à la bonne durée, qui montre quelque chose.
    func testHouseFilmIsWritten() async throws {
        for (move, name) in [(FilmMove.turn, "video-tour.png"), (.rooms, "video-pieces.png")] {
            let made = await Dollhouse.film(.home, storey: nil, move, ratio: 1)
            let (studio, whole) = try XCTUnwrap(made)
            var film = whole
            film.shots = Array(whole.shots.prefix(24))
            studio.scene.background.contents = UIColor.white
            let url = URL.temporaryDirectory.appending(path: "\(name).mp4")
            try await FilmWriter.write(film, studio, width: 480, height: 480, to: url) { _ in }
            let asset = AVURLAsset(url: url), tracks = try await asset.loadTracks(withMediaType: .video), track = try XCTUnwrap(tracks.first), size = try await track.load(.naturalSize), length = try await asset.load(.duration)
            XCTAssertEqual(size, CGSize(width: 480, height: 480)); XCTAssertEqual(length.seconds, 0.8, accuracy: 0.05)
            let still = AVAssetImageGenerator(asset: asset)
            still.requestedTimeToleranceBefore = .zero; still.requestedTimeToleranceAfter = .zero
            let image = UIImage(cgImage: try await still.image(at: CMTime(value: 12, timescale: 30)).image)
            XCTAssertGreaterThan(spread(image), 60, "\(name) : image unie")
            let shown = XCTAttachment(image: image)
            shown.name = name; shown.lifetime = .keepAlways
            add(shown)
            try? FileManager.default.removeItem(at: url)
        }
    }
    /// Écart entre le plus clair et le plus sombre d'une image.
    private func spread(_ i: UIImage) -> Int {
        guard let source = i.cgImage else { return 0 }
        var p = [UInt8](repeating: 0, count: 32 * 32 * 4)
        p.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(source, in: CGRect(x: 0, y: 0, width: 32, height: 32)) }
        let green = stride(from: 1, to: p.count, by: 4).map { Int(p[$0]) }
        return (green.max() ?? 0) - (green.min() ?? 0)
    }
    /// L'image réglée à l'écran et celle des fichiers partagés viennent du même calcul.
    func testImageSettingsLookTheSameOnScreenAndInFiles() throws {
        let gpu = try XCTUnwrap(MTLCreateSystemDefaultDevice()), scene = SCNScene(), camera = SCNNode(), r = SCNRenderer(device: gpu)
        camera.camera = SCNCamera(); camera.camera?.usesOrthographicProjection = true; camera.camera?.orthographicScale = 0.5
        camera.position = SCNVector3(0.5, 0.5, 3)
        scene.rootNode.addChildNode(camera)
        r.scene = scene; r.pointOfView = camera
        var p = Painting()
        p.positions = [F3(0, 0, 0), F3(1, 0, 0), F3(1, 1, 0), F3(0, 1, 0)]; p.spots = [SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0), SIMD2(0, 0)]
        p.triangles = [0, 1, 2, 0, 2, 3]; p.pages = [0..<6]; p.side = 16
        var bright = Finish(), soft = Finish()
        bright.light = 0.5; bright.contrast = 0.4; bright.warmth = -0.3; bright.colour = 0.3
        soft.light = -0.4; soft.contrast = -0.3; soft.warmth = 0.6; soft.colour = -0.4
        for finish in [Finish.original, bright, soft] {
            for colour in [[200, 120, 60], [90, 140, 180], [235, 232, 225], [30, 28, 26]] as [[UInt8]] {
                let page = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { c in UIColor(red: CGFloat(colour[0]) / 255, green: CGFloat(colour[1]) / 255, blue: CGFloat(colour[2]) / 255, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 16, height: 16)) }
                let n = SCNNode(geometry: SkinScene.form(p, [page], finish))
                scene.rootNode.addChildNode(n)
                defer { n.removeFromParentNode() }
                let image = try XCTUnwrap(r.snapshot(atTime: 0, with: CGSize(width: 32, height: 32), antialiasingMode: .none).cgImage)
                var seen = [UInt8](repeating: 0, count: 32 * 32 * 4), asked = colour
                seen.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 128, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32)) }
                finish.develop(&asked)
                for k in 0..<3 { XCTAssertEqual(Int(seen[(16 * 32 + 16) * 4 + k]), Int(asked[k]), accuracy: 6, "\(colour) \(finish)") }
            }
        }
    }
    func testPlansAreKeptRenamedAndDeleted() throws {
        let s = try app().survey, id = try XCTUnwrap(s.buildings.first?.id), room = try XCTUnwrap(s.buildings.first?.plan.rooms.first?.id)
        s.change(id) { $0.plan.rename(room, to: "Atelier"); $0.name = "Grange" }
        s.keep(.init(kind: .distance, value: 1.2, margin: 0.02), name: " ")
        s.reload()
        XCTAssertEqual(s.building(id)?.name, "Grange")
        XCTAssertEqual(s.building(id)?.plan.rooms.first?.name, "Atelier")
        XCTAssertEqual(s.measures.map(\.name), ["Longueur"])
        s.delete(id)
        s.reload()
        XCTAssertNil(s.building(id))
    }
    /// La montre reçoit la liste des plans, et chaque changement déclenche un nouvel envoi.
    func testPlansReachTheWatch() throws {
        let a = try app(), id = try XCTUnwrap(a.survey.buildings.first?.id)
        var changes = 0
        a.survey.onBuildingsChange = { changes += 1 }
        a.survey.change(id) { $0.name = "Grange" }
        XCTAssertEqual(changes, 1)
        guard case .snapshot(let s)? = a.watch.handle(WatchMessage(.action(.refresh)))?.payload else { return XCTFail() }
        XCTAssertEqual(s.plans, [.init(id: id, name: "Grange", detail: "44,0 m² · 3 pièces")])
    }
    private func remote(_ c: SurveyCommand, sentAt date: Date = Date(), _ a: AppModel) -> MessagePayload? { a.watch.handle(WatchMessage(date: date, .action(.survey(c))))?.payload }
    func testWatchDrivesTheMeterOnlyWhileItIsOpen() throws {
        let a = try app()
        let closed = remote(.point, a)
        XCTAssertEqual(closed, .survey(.closed))
        let m = MeterModel(a.survey)
        a.survey.open(m)
        guard case .survey(let empty)? = remote(.status, a) else { return XCTFail("état attendu") }
        XCTAssertEqual(empty.commands, [.point])
        // Sans point, « Annuler » n'est pas proposé, donc refusé sans effet.
        _ = remote(.undo, a)
        m.demonstrate()
        guard case .survey(let done)? = remote(.status, a) else { return XCTFail("état attendu") }
        XCTAssertEqual(done.title, "2,43 m")
        XCTAssertEqual(done.commands, [.reset, .undo])
        // Un geste en retard ne fait rien.
        guard case .failure? = remote(.undo, sentAt: Date(timeIntervalSinceNow: -30), a) else { return XCTFail("refus attendu") }
        XCTAssertEqual(m.shots.count, 2)
        _ = remote(.undo, a)
        XCTAssertEqual(m.shots.count, 1)
        a.survey.close(m)
        let after = remote(.undo, a)
        XCTAssertEqual(after, .survey(.closed))
        XCTAssertEqual(m.shots.count, 1)
    }
    /// La montre ouvre un écran de l'iPhone seulement quand il est visible, et jamais par-dessus un scan.
    func testWatchOpensAScreenOnlyWhenItCanBeSeen() throws {
        let a = try app()
        XCTAssertEqual(remote(.status, a), .survey(.closed))
        XCTAssertNotNil(remote(.openMeter, a)); XCTAssertTrue(a.scannerPath.isEmpty)
        var asked: [Door.Kind] = []
        a.survey.isVisible = true
        a.survey.onOpen = { asked.append($0.kind); return true }
        XCTAssertEqual(remote(.status, a), .survey(.doors))
        _ = remote(.openScan, a); _ = remote(.openMeter, a)
        XCTAssertEqual(asked, [.scan, .meter])
        let m = MeterModel(a.survey)
        a.survey.open(m)
        _ = remote(.openPlan, a)
        XCTAssertEqual(asked.count, 2, "un écran de mesure est déjà ouvert")
        // Une note sans scan en cours est refusée, et la montre le dit.
        guard case .failure? = a.watch.handle(WatchMessage(.action(.note(try XCTUnwrap(SurveyNote("Fuite"))))))?.payload else { return XCTFail("refus attendu") }
    }
    /// Une vue à l'échelle remplit exactement l'image : sinon, le PDF mentirait sur les longueurs.
    func testStraightViewIsToScale() throws {
        var s = Skin()
        // Deux panneaux de 50 cm sur 1 m, à un mètre l'un de l'autre, face à +z.
        for x in [Float(0), 1.5] {
            let first = UInt32(s.positions.count)
            s.positions += [SIMD3(x, 0, 0), SIMD3(x + 0.5, 0, 0), SIMD3(x + 0.5, 1, 0), SIMD3(x, 1, 0)]
            s.normals += [SIMD3<Float>](repeating: SIMD3(0, 0, 1), count: 4); s.colours += [SIMD4<UInt8>](repeating: SIMD4(200, 20, 20, 255), count: 4)
            s.triangles += [first, first + 1, first + 2, first, first + 2, first + 3]
        }
        let scene = SkinScene()
        scene.show(s, voxel: 0.01)
        let image = try XCTUnwrap(scene.picture(.front, cutAt: nil, size: V2(2, 1))?.cgImage)
        XCTAssertEqual(Double(image.width) / Double(image.height), 2, accuracy: 0.01)
        var raw = [UInt8](repeating: 0, count: 200 * 100 * 4)
        let c = try XCTUnwrap(CGContext(data: &raw, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 800, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        c.draw(image, in: CGRect(x: 0, y: 0, width: 200, height: 100))
        // Un pixel vaut un centimètre.
        func isRed(_ x: Int, _ y: Int) -> Bool { raw[(y * 200 + x) * 4 + 1] < 120 }
        for y in [3, 50, 96] { XCTAssertTrue(isRed(3, y) && isRed(46, y) && isRed(154, y) && isRed(196, y), "ligne \(y)"); XCTAssertFalse(isRed(54, y) || isRed(100, y) || isRed(146, y), "ligne \(y)") }
        XCTAssertEqual(scene.low, [0, 0, 0]); XCTAssertEqual(scene.high, [1, 1, 1])
        let data = PlanDrawing.sheet(try XCTUnwrap(Paper(V2(2, 1), scale: 10)), scene.picture(.front, cutAt: nil, size: V2(2, 1)), [], size: V2(2, 1), title: "Façade", detail: "Face"), page = try XCTUnwrap(PDFDocument(data: data)?.page(at: 0))
        XCTAssertEqual(page.bounds(for: .mediaBox).width, 297 * 72 / 25.4, accuracy: 1); XCTAssertTrue(page.string?.contains("Échelle 1/10") == true)
    }
    func testLaserTextStaysPlain() {
        XCTAssertEqual(LaserModel.text(2.3456), "2,346")
    }
    func testShakyPointIsRefused() throws {
        let m = MeterModel(try app().survey)
        // Une image isolée, sans demande, ne compte pas.
        m.receive(V3(0, 0, -1), camera: .zero)
        m.take()
        for i in 0..<10 { m.receive(V3(Double(i) * 0.02, 0, -1), camera: .zero) }
        XCTAssertTrue(m.shots.isEmpty)
        XCTAssertNotNil(m.problem)
        XCTAssertFalse(m.isTaking)
        m.take()
        XCTAssertNil(m.problem)
        for i in 0..<10 { m.receive(V3(Double(i % 2) * 0.002, 0, -1), camera: .zero) }
        XCTAssertEqual(m.shots.count, 1)
        XCTAssertNil(m.result)
        m.kind = .area
        XCTAssertTrue(m.shots.isEmpty, "changer de mesure repart de zéro")
    }
    /// Le modèle décrit ; les chiffres viennent du relevé.
    func testSheetRefusesInventedFigures() {
        let p = FloorPlan.example
        XCTAssertTrue(Assistant.hasNoFigure("Le salon a une porte. La pièce 1 a un passage.", in: p))
        XCTAssertFalse(Assistant.hasNoFigure("Le salon mesure 25 m².", in: p))
        let prompt = Assistant.sheetPrompt(p)
        XCTAssertTrue(prompt.contains("Salon : ouvertures : fenêtre, porte ; équipements : table"), prompt)
        XCTAssertFalse(prompt.contains("20,0"))
        XCTAssertTrue(Assistant.figures(p).contains("Salon : 20,0 m², hauteur 2,50 m"))
    }
    func testCameraUseIsExplained() {
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription"))
        XCTAssertNotNil(Bundle.main.object(forInfoDictionaryKey: "NSMotionUsageDescription"))
    }

    /// Régression : le scanner était libéré dès sa création et le radar restait muet.
    func testScannerLivesAsLongAsItsStream() async throws {
        weak var scanner: BLEScanner?
        var stream: AsyncStream<BLEScanner.Event>? = {
            let s = BLEScanner()
            scanner = s
            return s.events()
        }()
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertNotNil(stream)
        XCTAssertNotNil(scanner, "le flux doit retenir le scanner")
        stream = nil
        for _ in 0..<40 where scanner != nil { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertNil(scanner, "le scanner doit être libéré avec son flux")
    }
    /// Le simulateur n'a pas de Bluetooth : le radar doit le dire, pas attendre en silence.
    func testRadarReportsWhyItHearsNothing() async throws {
        let a = try app()
        a.start()
        let listening = Task { await a.bluetooth.start() }
        for _ in 0..<100 where a.bluetooth.problem == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(a.bluetooth.problem)
        a.bluetooth.stop()
        await listening.value
        XCTAssertFalse(a.bluetooth.isScanning)
    }
    func testDiagnosticHidesNamesPlacesAndSizes() throws {
        let a = try app(), id = try XCTUnwrap(a.survey.buildings.first?.id), room = try XCTUnwrap(a.survey.buildings.first?.plan.rooms.first?.id)
        a.survey.change(id) { $0.name = "Mercure"; $0.plan.rename(room, to: "Coffre") }
        a.map.beginPlacing(); a.map.drop(at: .init(latitude: 43.6123, longitude: 1.4456))
        let json = String(decoding: try JSONEncoder.export.encode(Diagnostic(a)), as: UTF8.self)
        XCTAssertTrue(json.contains("\"rooms\" : 3"), json)
        for secret in ["Mercure", "Coffre", "Chambre", "43.6", "1.44"] { XCTAssertFalse(json.contains(secret), secret) }
    }
    /// Les données des outils retirés s'effacent sur demande, sans toucher à ce que l'app utilise.
    func testPreviousDataIsErasedAloneAndOnDemand() throws {
        let files = FileManager.default, folder = URL.applicationSupportDirectory
        let mine = folder.appending(path: "Plans-temoin"), old = ["CyberWatch.store", "CyberWatch.store-wal"].map { folder.appending(path: $0) }, evidence = folder.appending(path: "Evidence")
        defer { try? files.removeItem(at: mine) }
        try files.createDirectory(at: evidence, withIntermediateDirectories: true)
        try files.createDirectory(at: mine, withIntermediateDirectories: true)
        for f in old + [evidence.appending(path: "preuve")] { try Data("x".utf8).write(to: f) }
        XCTAssertTrue(PreviousData.isPresent)
        try PreviousData.erase()
        XCTAssertFalse(PreviousData.isPresent)
        XCTAssertTrue(files.fileExists(atPath: mine.path))
        XCTAssertNoThrow(try PreviousData.erase(), "déjà effacé")
    }
}
