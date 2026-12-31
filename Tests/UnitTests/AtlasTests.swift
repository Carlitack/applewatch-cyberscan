@testable import Atlas
import CyberCore
import Foundation
import SensorKit
import XCTest

final class AtlasTests: XCTestCase {
    private func p(_ lat: Double, _ lon: Double) -> GeoPoint { GeoPoint(latitude: lat, longitude: lon) }

    // MARK: Découverte

    func testDiscoveryKeepsPlacesToVisitInOrder() throws {
        let (found, next) = try DiscoveryService.parse(Data(Self.wikipedia.utf8))
        XCTAssertEqual(next, 50)
        XCTAssertEqual(found.map(\.title), ["Capitole de Toulouse", "Musée Saint-Raymond", "Basilique Saint-Sernin de Toulouse", "Stade des Ponts-Jumeaux",
                                            "Place du Capitole (Toulouse)", "Couvent des Jacobins de Toulouse", "Pont Neuf (Toulouse)"])
        XCTAssertEqual(found.map(\.kind), [.monument, .museum, .sacred, .sport, .monument, .sacred, .monument])
        XCTAssertEqual(found[0].page.host, "fr.wikipedia.org")
        XCTAssertNotNil(found[0].image)
    }
    func testClassification() {
        typealias K = Discovery.Kind
        XCTAssertEqual(K.classify(title: "Musée du Louvre", description: "musée d'art et d'archéologie à Paris, France"), .museum)
        XCTAssertEqual(K.classify(title: "Château de Monbazillac", description: "château fort français situé à Monbazillac"), .castle)
        XCTAssertEqual(K.classify(title: "Hôtel des Invalides", description: "monument du XVIIe siècle situé dans le 7e arrondissement de Paris"), .monument)
        XCTAssertNil(K.classify(title: "Pont-du-Château", description: "commune française du département du Puy-de-Dôme"))
        XCTAssertNil(K.classify(title: "Bataille de Bergerac", description: "bataille de la guerre de Cent Ans"))
        XCTAssertNil(K.classify(title: "Carmes (métro de Toulouse)", description: "station du métro de Toulouse"))
        XCTAssertNil(K.classify(title: "Banque de France", description: "banque centrale de la France"))
    }
    func testOnlyARoundedPositionIsSent() {
        let u = DiscoveryService.searchURL(p(43.6044621, 1.4442469), radius: 2400, offset: 0).absoluteString
        XCTAssertTrue(u.contains("43.604,1.444"), u)
        XCTAssertFalse(u.contains("43.6044"), u)
        XCTAssertTrue(u.contains("3km"), u)
        XCTAssertTrue(DiscoveryService.searchURL(p(0, 0), radius: 900_000, offset: 0).absoluteString.contains("10km"))
    }
    func testForeignLinksAreRefused() throws {
        let json = #"{"query":{"pages":[{"pageid":1,"title":"Musée A","coordinates":[{"lat":1,"lon":1}],"fullurl":"https://exemple.fr/x"},{"pageid":2,"title":"Musée B","coordinates":[{"lat":1,"lon":1}],"fullurl":"https://fr.wikipedia.org/wiki/B","thumbnail":{"source":"https://exemple.fr/i.png"}}]}}"#
        let r = try DiscoveryService.parse(Data(json.utf8)).0
        XCTAssertEqual(r.map(\.id), [2]); XCTAssertNil(r[0].image)
        XCTAssertEqual(try DiscoveryService.parse(Data(#"{"batchcomplete":true}"#.utf8)).0, [])
        XCTAssertThrowsError(try DiscoveryService.parse(Data("<html>".utf8)))
    }

    // MARK: Guidage

    /// Un kilomètre et demi vers le nord, puis vers l'est.
    private func guide() -> RouteGuide {
        RouteGuide(path: [p(43.600, 1.440), p(43.609, 1.440), p(43.609, 1.446)],
                   steps: [.init(instruction: "", distance: 0), .init(instruction: "Prenez la rue A", distance: 995), .init(instruction: "Tournez à droite", distance: 484)])!
    }
    func testGuideFollowsTheRoute() {
        var g = guide()
        let a = g.update(p(43.6045, 1.4401))
        XCTAssertEqual(a.offset, 8, accuracy: 1)
        XCTAssertEqual(a.along, g.length * 0.337, accuracy: 15)
        XCTAssertEqual(a.nextStep.map { g.steps[$0].instruction }, "Tournez à droite")
        XCTAssertEqual(a.distanceToNext, 500, accuracy: 10)
        let b = g.update(p(43.609, 1.4459))
        XCTAssertNil(b.nextStep); XCTAssertEqual(b.remaining, 8, accuracy: 2)
        XCTAssertNil(RouteGuide(path: [p(1, 1)], steps: []))
        XCTAssertNil(RouteGuide(path: [p(1, 1), p(1, 1)], steps: []))
    }
    func testOutAndBackKeepsItsDirection() {
        // Aller puis retour par la même rue.
        var g = RouteGuide(path: [p(43.600, 1.44), p(43.609, 1.44), p(43.600, 1.44)], steps: [])!
        XCTAssertLessThan(g.update(p(43.602, 1.44)).along, 300)
        _ = g.update(p(43.606, 1.44)); _ = g.update(p(43.6089, 1.44)); _ = g.update(p(43.6085, 1.44))
        for lat in stride(from: 43.608, through: 43.602, by: -0.001) { _ = g.update(p(lat, 1.44)) }
        XCTAssertGreaterThanOrEqual(g.update(p(43.601, 1.44)).along, 0)
    }
    func testAnnouncementsArrivalAndReroute() {
        var g = guide(), s = GuidanceState(lead: 40)
        XCTAssertNil(s.react(to: g.update(p(43.6045, 1.44)), accuracy: 5, steps: g.steps))
        let near = g.update(p(43.6087, 1.44))
        XCTAssertEqual(s.react(to: near, accuracy: 5, steps: g.steps), .announce("Dans 30 mètres, Tournez à droite"))
        XCTAssertNil(s.react(to: near, accuracy: 5, steps: g.steps), "une seule annonce par manœuvre")
        let lost = g.update(p(43.6087, 1.438))
        XCTAssertNil(s.react(to: lost, accuracy: 5, steps: g.steps)); XCTAssertNil(s.react(to: lost, accuracy: 5, steps: g.steps))
        XCTAssertEqual(s.react(to: lost, accuracy: 5, steps: g.steps), .reroute)
        XCTAssertNil(s.react(to: lost, accuracy: 500, steps: g.steps), "position trop vague")
        let end = g.update(p(43.609, 1.446))
        XCTAssertEqual(s.react(to: end, accuracy: 5, steps: g.steps), .arrived)
        XCTAssertNil(s.react(to: end, accuracy: 5, steps: g.steps))
    }
    func testMeasures() {
        XCTAssertEqual(Measure.distance(147), "150 m"); XCTAssertEqual(Measure.distance(1540), "1,5 km"); XCTAssertEqual(Measure.distance(23_400), "23 km")
        XCTAssertEqual(Measure.duration(20), "1 min"); XCTAssertEqual(Measure.duration(3900), "1 h 05")
    }

    // MARK: Lieux et trajets

    func testTrackIgnoresGPSJitter() {
        var t = Track(name: "Balade"); let d = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(t.add(p(43.6, 1.44), altitude: 100, accuracy: 5, at: d))
        XCTAssertFalse(t.add(p(43.60001, 1.44), altitude: 100, accuracy: 5, at: d + 5), "tremblement à l'arrêt")
        XCTAssertFalse(t.add(p(43.7, 1.44), altitude: 100, accuracy: 200, at: d + 6), "relevé imprécis")
        XCTAssertTrue(t.add(p(43.601, 1.44), altitude: nil, accuracy: 5, at: d + 60))
        XCTAssertEqual(t.distance, 111, accuracy: 1); XCTAssertEqual(t.duration, 60)
    }
    /// Marche vers le nord, un relevé tous les 11 mètres et toutes les 10 secondes.
    private func walk(_ o: inout Outing, from lat: Double, count: Int, at start: Date, climb: Double = 0) -> [Outing.Lap] {
        (0..<count).compactMap { i in o.add(p(lat + Double(i) * 0.0001, 1.44), altitude: 100 + Double(i) * climb, accuracy: 5, at: start + Double(i) * 10) }
    }
    func testOutingIgnoresWhatHappensDuringAPause() throws {
        let d = Date(timeIntervalSince1970: 1_000)
        var o = Outing(activity: .walk, name: "Balade", at: d)
        XCTAssertNil(o.add(p(43.5, 1.44), altitude: nil, accuracy: 5, at: d - 60), "position d'avant le départ")
        XCTAssertTrue(o.track.fixes.isEmpty)
        _ = walk(&o, from: 43.6, count: 11, at: d)
        o.pause(at: d + 100); o.pause(at: d + 150)
        XCTAssertTrue(o.isPaused)
        _ = walk(&o, from: 43.7, count: 5, at: d + 200)
        XCTAssertEqual(o.track.fixes.count, 11, "rien n'est relevé en pause")
        XCTAssertEqual(o.elapsed(at: d + 900), 100)
        o.resume(at: d + 1000)
        _ = walk(&o, from: 43.8, count: 11, at: d + 1000)
        XCTAssertEqual(o.track.distance, 222, accuracy: 2, "le saut de la pause ne compte pas")
        XCTAssertEqual(o.elapsed(at: d + 1100), 200)
        let t = try XCTUnwrap(o.finished(at: d + 1100))
        XCTAssertEqual(t.segments.map(\.count), [11, 11]); XCTAssertEqual(t.activeDuration, 200)
        XCTAssertEqual(t.averageSpeed, 1.11, accuracy: 0.02)
        XCTAssertEqual(String(decoding: GPX.export(tracks: [t]), as: UTF8.self).components(separatedBy: "<trkseg>").count - 1, 2)
    }
    func testOutingCountsKilometresOnce() {
        let d = Date(timeIntervalSince1970: 0)
        var o = Outing(activity: .run, name: "Course", at: d)
        let laps = walk(&o, from: 43.6, count: 200, at: d)
        XCTAssertEqual(laps.map(\.number), [1, 2]); XCTAssertEqual(o.laps, laps)
        XCTAssertEqual(laps[0].duration, 900, accuracy: 10); XCTAssertEqual(laps[1].duration, 900, accuracy: 10)
        // Un tunnel : trois kilomètres d'un coup ne font qu'une annonce.
        let after = o.add(p(43.65, 1.44), altitude: nil, accuracy: 5, at: d + 3000)
        XCTAssertEqual(after?.number, 5)
        XCTAssertNil(o.add(p(43.6501, 1.44), altitude: nil, accuracy: 5, at: d + 3010))
    }
    func testOutingSurvivesAnInterruptedApp() throws {
        let d = Date(timeIntervalSince1970: 0)
        var o = Outing(activity: .bike, name: "Vélo", at: d)
        XCTAssertNil(o.recovered(), "rien à garder")
        _ = walk(&o, from: 43.6, count: 11, at: d)
        let copy = try JSONDecoder().decode(Outing.self, from: JSONEncoder().encode(o))
        XCTAssertEqual(copy, o); XCTAssertEqual(copy.recovered()?.activeDuration, 100, "le temps passé app fermée ne compte pas")
    }
    func testAscentIgnoresGPSNoise() {
        var flat = Track(name: ""), hill = Track(name: ""); let d = Date(timeIntervalSince1970: 0)
        for i in 0..<100 {
            flat.add(p(43.6 + Double(i) * 0.0001, 1.44), altitude: i.isMultiple(of: 2) ? 100 : 104, accuracy: 5, at: d + Double(i))
            hill.add(p(43.6 + Double(i) * 0.0001, 1.44), altitude: 100 + Double(i <= 50 ? i : 100 - i), accuracy: 5, at: d + Double(i))
        }
        XCTAssertEqual(flat.ascent, 0); XCTAssertEqual(hill.ascent, 50)
    }
    /// Tour d'un terrain, un relevé tous les cinq mètres.
    private func lap(_ corners: [(Double, Double)]) -> Track {
        var t = Track(name: "Tour"), n = 0
        for (a, b) in zip(corners, corners.dropFirst()) {
            let l = hypot(b.0 - a.0, b.1 - a.1), steps = Int(l / 5)
            for i in 0..<steps { let k = Double(i) / Double(steps), x = a.0 + (b.0 - a.0) * k, y = a.1 + (b.1 - a.1) * k; t.add(p(45 + y / 111_132, 3 + x / 78_847), altitude: nil, accuracy: 4, at: Date(timeIntervalSince1970: Double(n) * 4)); n += 1 }
        }
        return t
    }
    func testWalkingAroundALandGivesItsSize() throws {
        let land = lap([(0, 0), (100, 0), (100, 80), (0, 80), (0, 0)])
        XCTAssertEqual(try XCTUnwrap(land.enclosed), 8000, accuracy: 120); XCTAssertEqual(land.enclosedText, "environ 8000 m²")
        XCTAssertEqual(lap([(0, 0), (400, 0), (400, 300), (0, 300), (0, 0)]).enclosedText, "environ 12,0 ha")
        XCTAssertNil(lap([(0, 0), (100, 0), (100, 80)]).enclosed, "le tour n'est pas fermé")
        XCTAssertNil(lap([(0, 0), (100, 0), (0, 80), (100, 80), (0, 0)]).enclosed, "un huit compterait une boucle en moins")
        XCTAssertNil(lap([(0, 0), (300, 0), (0, 0)]).enclosed, "un aller-retour n'entoure rien"); XCTAssertNil(Track(name: "").enclosed)
    }
    func testLongTracksAreThinnedForDrawing() {
        var t = Track(name: ""); let d = Date(timeIntervalSince1970: 0)
        for i in 0..<5000 { t.add(p(43 + Double(i) * 0.0001, 1.44), altitude: nil, accuracy: 5, at: d + Double(i)) }
        let line = t.lines(limit: 400)[0]
        XCTAssertLessThanOrEqual(line.count, 402); XCTAssertEqual(line.first, t.fixes.first?.point); XCTAssertEqual(line.last, t.fixes.last?.point)
        XCTAssertEqual(Track(name: "").lines().count, 0)
    }
    func testTracksSavedBeforeOutingsStillOpen() throws {
        var t = Track(name: "Ancien"); t.add(p(43.6, 1.44), altitude: 1, accuracy: 5, at: Date(timeIntervalSince1970: 0)); t.add(p(43.601, 1.44), altitude: 1, accuracy: 5, at: Date(timeIntervalSince1970: 60))
        let json = try JSONEncoder().encode(t)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("breaks"))
        let old = try JSONDecoder().decode(Track.self, from: json)
        XCTAssertEqual(old, t); XCTAssertEqual(old.segments.count, 1); XCTAssertEqual(old.activeDuration, 60)
    }
    func testOutingMeasures() {
        XCTAssertEqual(Measure.odometer(999.9), "999 m"); XCTAssertEqual(Measure.odometer(3421), "3,42 km"); XCTAssertEqual(Measure.odometer(123_456), "123,5 km")
        XCTAssertEqual(Measure.clock(-1), "00:00"); XCTAssertEqual(Measure.clock(725), "12:05"); XCTAssertEqual(Measure.clock(3725), "1:02:05")
        XCTAssertEqual(Measure.speed(5.11), "18,4 km/h"); XCTAssertEqual(Measure.pace(1000.0 / 330), "5:30 /km"); XCTAssertEqual(Measure.pace(0.1), "—")
    }
    func testAtlasRoundTripAndUnreadableFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("atlas.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertEqual(try Atlas.load(from: url), Atlas())
        var a = Atlas(); a.places = [Place(name: "Maison", note: "code", point: p(43.6, 1.44), icon: .home, tint: .blue)]
        try a.save(to: url)
        XCTAssertEqual(try Atlas.load(from: url), a)
        try Data("abîmé".utf8).write(to: url)
        XCTAssertThrowsError(try Atlas.load(from: url), "un fichier illisible n'est pas pris pour une carte vide")
    }
    func testGPXIsEscaped() {
        var t = Track(name: "A & B"); t.add(p(1, 2), altitude: 3, accuracy: 1, at: Date(timeIntervalSince1970: 0))
        let x = String(decoding: GPX.export(places: [Place(name: "<b>\u{1}\"x\"", note: "n", point: p(43.6, 1.44))], tracks: [t]), as: UTF8.self)
        XCTAssertTrue(x.contains("<name>&lt;b&gt;&quot;x&quot;</name><desc>n</desc>"), x)
        XCTAssertTrue(x.contains("<trk><name>A &amp; B</name>"), x)
        XCTAssertTrue(x.contains("<trkpt lat=\"1.0\" lon=\"2.0\"><ele>3.0</ele><time>1970-01-01T00:00:00Z</time>"), x)
    }

    /// Extrait d'une vraie réponse de fr.wikipedia.org (Toulouse, décembre 2026).
    private static let wikipedia = #"""
{
 "continue": {
  "gsroffset": 50
 },
 "query": {
  "pages": [
   {
    "pageid": 2996,
    "title": "Toulouse",
    "index": 1,
    "coordinates": [
     {
      "lat": 43.604482,
      "lon": 1.443962,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/d/d0/Montage_Toulouse_3.jpg/330px-Montage_Toulouse_3.jpg",
     "width": 320,
     "height": 384
    },
    "description": "ville française chef-lieu de la Haute-Garonne et de la région Occitanie",
    "fullurl": "https://fr.wikipedia.org/wiki/Toulouse"
   },
   {
    "pageid": 85781,
    "title": "Basilique Saint-Sernin de Toulouse",
    "index": 17,
    "coordinates": [
     {
      "lat": 43.608485,
      "lon": 1.442126,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/7f/Basilique_Saint-Sernin_de_Toulouse_-_exposition_ouest-1-.jpg/330px-Basilique_Saint-Sernin_de_Toulouse_-_exposition_ouest-1-.jpg",
     "width": 320,
     "height": 179
    },
    "description": "basilique située à Toulouse en Haute-Garonne, France",
    "fullurl": "https://fr.wikipedia.org/wiki/Basilique_Saint-Sernin_de_Toulouse"
   },
   {
    "pageid": 85783,
    "title": "Couvent des Jacobins de Toulouse",
    "index": 41,
    "coordinates": [
     {
      "lat": 43.60388869,
      "lon": 1.44020618,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/a/ae/Couvent_des_Jacobins_de_Toulouse.jpg/330px-Couvent_des_Jacobins_de_Toulouse.jpg",
     "width": 320,
     "height": 329
    },
    "description": "ensemble conventuel à Toulouse",
    "fullurl": "https://fr.wikipedia.org/wiki/Couvent_des_Jacobins_de_Toulouse"
   },
   {
    "pageid": 85786,
    "title": "Pont Neuf (Toulouse)",
    "index": 47,
    "coordinates": [
     {
      "lat": 43.599444,
      "lon": 1.439722,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/5/57/Le_Pont-Neuf_de_Toulouse.jpg/330px-Le_Pont-Neuf_de_Toulouse.jpg",
     "width": 320,
     "height": 214
    },
    "description": "pont de Toulouse",
    "fullurl": "https://fr.wikipedia.org/wiki/Pont_Neuf_(Toulouse)"
   },
   {
    "pageid": 85795,
    "title": "Place du Capitole (Toulouse)",
    "index": 36,
    "coordinates": [
     {
      "lat": 43.6043,
      "lon": 1.44334,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/4/4e/Toulouse_Capitole_Night_Wikimedia_Commons.jpg/330px-Toulouse_Capitole_Night_Wikimedia_Commons.jpg",
     "width": 320,
     "height": 192
    },
    "description": "place de Toulouse, en France",
    "fullurl": "https://fr.wikipedia.org/wiki/Place_du_Capitole_(Toulouse)"
   },
   {
    "pageid": 85838,
    "title": "Capitole de Toulouse",
    "index": 15,
    "coordinates": [
     {
      "lat": 43.60444444,
      "lon": 1.444,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/4/4e/Toulouse_Capitole_Night_Wikimedia_Commons.jpg/330px-Toulouse_Capitole_Night_Wikimedia_Commons.jpg",
     "width": 320,
     "height": 192
    },
    "description": "mairie de Toulouse (Haute-Garonne)",
    "fullurl": "https://fr.wikipedia.org/wiki/Capitole_de_Toulouse"
   },
   {
    "pageid": 88958,
    "title": "Gare de Toulouse-Matabiau",
    "index": 6,
    "coordinates": [
     {
      "lat": 43.611322,
      "lon": 1.454112,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/f/fb/Gare_de_Toulouse-Matabiau_-_Facade_et_le_Parvis_Canal.jpg/330px-Gare_de_Toulouse-Matabiau_-_Facade_et_le_Parvis_Canal.jpg",
     "width": 320,
     "height": 142
    },
    "description": "gare ferroviaire française",
    "fullurl": "https://fr.wikipedia.org/wiki/Gare_de_Toulouse-Matabiau"
   },
   {
    "pageid": 105622,
    "title": "Balma",
    "index": 19,
    "coordinates": [
     {
      "lat": 43.61111111,
      "lon": 1.49944444,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/1/1e/Balma_Lotissement_3.jpg/330px-Balma_Lotissement_3.jpg",
     "width": 320,
     "height": 240
    },
    "description": "commune française du département de la Haute-Garonne",
    "fullurl": "https://fr.wikipedia.org/wiki/Balma"
   },
   {
    "pageid": 151264,
    "title": "Arrondissement de Toulouse",
    "index": 12,
    "coordinates": [
     {
      "lat": 43.6,
      "lon": 1.43333,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/e/ea/Haute-Garonne_-_Toulouse_arrondissement.svg/330px-Haute-Garonne_-_Toulouse_arrondissement.svg.png",
     "width": 320,
     "height": 337
    },
    "description": "arrondissement français",
    "fullurl": "https://fr.wikipedia.org/wiki/Arrondissement_de_Toulouse"
   },
   {
    "pageid": 476087,
    "title": "Musée Saint-Raymond",
    "index": 16,
    "coordinates": [
     {
      "lat": 43.60787,
      "lon": 1.44112,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/7/78/Mus%C3%A9e_Saint-Raymond_-_Toulouse.jpg/330px-Mus%C3%A9e_Saint-Raymond_-_Toulouse.jpg",
     "width": 320,
     "height": 192
    },
    "description": "musée situé à Toulouse, France",
    "fullurl": "https://fr.wikipedia.org/wiki/Mus%C3%A9e_Saint-Raymond"
   },
   {
    "pageid": 706394,
    "title": "Balma – Gramont (métro de Toulouse)",
    "index": 37,
    "coordinates": [
     {
      "lat": 43.62967778,
      "lon": 1.48298889,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/e/ea/M%C3%A9tro_Balma-Gramont.jpg/330px-M%C3%A9tro_Balma-Gramont.jpg",
     "width": 320,
     "height": 161
    },
    "description": "station du métro de Toulouse",
    "fullurl": "https://fr.wikipedia.org/wiki/Balma_%E2%80%93_Gramont_(m%C3%A9tro_de_Toulouse)"
   },
   {
    "pageid": 2115230,
    "title": "Stade des Ponts-Jumeaux",
    "index": 24,
    "coordinates": [
     {
      "lat": 43.6128,
      "lon": 1.417,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/a/a9/Stade_Toulousain_-_Stade_Ernest_Wallon.jpg/330px-Stade_Toulousain_-_Stade_Ernest_Wallon.jpg",
     "width": 320,
     "height": 211
    },
    "description": "enceinte sportive en France",
    "fullurl": "https://fr.wikipedia.org/wiki/Stade_des_Ponts-Jumeaux"
   },
   {
    "pageid": 3048819,
    "title": "Académie de Toulouse",
    "index": 3,
    "coordinates": [
     {
      "lat": 43.5780628,
      "lon": 1.4462174,
      "primary": true,
      "globe": "earth"
     }
    ],
    "thumbnail": {
     "source": "https://thumb.wikimedia.org/wikipedia/commons/thumb/0/07/Acad%C3%A9mie_de_Toulouse.svg/330px-Acad%C3%A9mie_de_Toulouse.svg.png",
     "width": 320,
     "height": 264
    },
    "description": "circonscription de l'Éducation nationale française",
    "fullurl": "https://fr.wikipedia.org/wiki/Acad%C3%A9mie_de_Toulouse"
   }
  ]
 }
}
"""#
}
