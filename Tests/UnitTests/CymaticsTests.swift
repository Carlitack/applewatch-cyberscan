import XCTest
@testable import Cymatics

final class CymaticsTests: XCTestCase {
    private static let data = try! Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Apps/CyberWatch-watchOS/roses.json"))

    /// Modes de la plaque libre, recalculés hors de ce code avec 40 chiffres.
    func testPlateModesMatchFortyDigitReference() {
        let table = BesselTable(), all = Plate.family(1, limit: 30, table)
        for (m, n, l) in [(0, 1, 3.01146121704832544), (1, 1, 4.52913754545790793), (2, 0, 2.29391302369925792), (3, 0, 3.49912764242092346), (4, 2, 11.9301609850432255),
                          (6, 0, 6.84168946926405222), (8, 4, 23.8444459454703462), (12, 1, 18.1282473266099508), (12, 3, 25.5516853338755397), (16, 0, 17.3765888744325839)] {
            let found = all.first { $0.m == m && $0.n == n }?.lambda ?? 0
            XCTAssertEqual(found, l, accuracy: 1e-12 * l, "mode (\(m),\(n))")
        }
        // Table interpolée contre calcul direct.
        for (m, x) in [(0, 0.3), (7, 12.34), (60, 71.77), (112, 140.013)] {
            XCTAssertEqual(table.shape(m, x, 0, 1), Bessel.pair(m, x, modified: false).0, accuracy: 1e-8)
        }
    }

    /// Zéros de Bessel connus (Abramowitz et Stegun, table 9.5).
    func testDrumModesAreBesselZeros() {
        let all = Drum.family(BesselTable())
        for (m, n, l) in [(0, 1, 2.404825557695773), (1, 1, 3.831705970207512), (2, 1, 5.135622301840683), (0, 2, 5.520078110286311), (3, 2, 9.761023129981669)] {
            XCTAssertEqual(all.first { $0.m == m && $0.n == n }?.lambda ?? 0, l, accuracy: 1e-12 * l)
        }
    }

    /// Figure forcée contre la solution exacte de l'équation de la plaque (fonction de Green, sans aucun mode).
    func testForcedPlateMatchesExactSolution() {
        let table = BesselTable()
        for (n, support, f, points) in [
            (1, 1.0, 700.0, [(0.2, 0.13, 5.800100e-06, 3.200999e-08), (0.45, 0, -2.474154e-06, 1.747782e-07), (0.7, 0.13, -9.788072e-06, -4.352406e-08), (0.93, 0, -5.893747e-07, -8.243582e-07)]),
            (12, 0.8, 4100.0, [(0.2, 0, -7.377736e-07, -3.154531e-08), (0.45, 0.13, 7.867223e-07, 2.384729e-08), (0.7, 0.13, -9.210014e-07, -1.662865e-08), (0.93, 0, 5.325215e-06, -5.663352e-07)]),
        ] {
            let drive = Drive(Plate.family(n, limit: n == 1 ? 64 : 112, table), radius: support, count: n, damping: 0, table: table)
            // Même amortissement que la référence : module d'élasticité complexe, facteur de perte de 1 %.
            func displacement(_ r: Double, _ angle: Double) -> (Double, Double) {
                drive.modes.indices.reduce((0.0, 0.0)) { sum, i in
                    let md = drive.modes[i], g = md.frequency, x = g * g - f * f, y = 0.01 * g * g, d = (x * x + y * y) * 4 * .pi * .pi
                    let shape = md.lambda == 0 ? (md.m == 0 ? 1 : r) : table.shape(md.m, md.lambda, md.c, r)
                    let w = drive.gains[i] * shape * cos(Double(md.m) * angle) / d
                    return (sum.0 + w * x, sum.1 - w * y)
                }
            }
            let top = points.map { hypot($0.2, $0.3) }.max()!
            for (r, t, a, b) in points {
                let w = displacement(r, t)
                XCTAssertLessThan(hypot(w.0 - a, w.1 - b) / top, 0.002, "N=\(n) r=\(r)")
            }
        }
    }

    func testWaterThresholdAndWavelength() {
        for (f, k, a) in [(40.0, 528.11728, 0.57896867), (62, 748.28165, 1.17948492), (150, 1417.20663, 5.35881942)] {
            let w = Water.faraday(f)
            XCTAssertEqual(w.k, k, accuracy: 1e-4); XCTAssertEqual(w.threshold, a, accuracy: 1e-7)
        }
    }

    /// Les pixels affichés ressemblent à la photo autant que l'écran l'annonce.
    func testDrawnRosesMatchTheirAnnouncedScore() async throws {
        let engine = try CymaticsEngine(roses: Self.data), roses = engine.roses
        XCTAssertEqual(roses.map(\.id), ["chartres", "chartres_s", "paris", "paris_s", "strasbourg", "laon"])
        for r in roses {
            XCTAssertEqual(r.chord(12).count, 12); XCTAssertEqual(r.chord(12).reduce(0) { $0 + $1.share }, 1, accuracy: 0.002)
            XCTAssertTrue(r.chord(12).allSatisfy { $0.confidence != nil && 20...16000 ~= $0.frequency })
            for s in [Subject.chord(rose: r.id, notes: 12), .single(rose: r.id, frequency: r.best.frequency), .instant(rose: r.id, count: 999)] {
                let f = await engine.figure(s, size: 240), figure = try XCTUnwrap(f), score = try XCTUnwrap(figure.score)
                // La photo de référence, réduite à 75 × 48 points, a moins de détails : la mesure est un peu plus haute.
                XCTAssertEqual(similarity(figure, r), score, accuracy: 0.05, "\(s)")
                if case .single = s { XCTAssertEqual(score, r.best.score, accuracy: 0.02, r.id) }
            }
        }
        let missing = await engine.figure(.chord(rose: "?", notes: 3), size: 40)
        XCTAssertNil(missing)
    }
    /// Pixels lus en polaire, repliés sur un secteur et son miroir, puis corrélés avec la photo repliée de la même façon.
    private func similarity(_ f: Figure, _ r: Rose) -> Double {
        let t = [UInt8](Data(base64Encoded: r.target)!), half = Double(f.size) / 2
        var a: [Double] = [], b: [Double] = [], w: [Double] = []
        for j in 2..<73 { for k in 0..<48 {
            var v = 0.0
            for s in 0..<r.symmetry { for sign in [1.0, -1] {
                let angle = (Double(s) + sign * (Double(k) + 0.25) / 48) * 2 * .pi / Double(r.symmetry), d = (Double(j) + 0.5) / 75 * half
                let o = (Int(half + d * sin(angle)) * f.size + Int(half + d * cos(angle))) * 4
                v += Double(f.pixels[o]) + Double(f.pixels[o + 2])
            } }
            // La photo repliée est rangée par demi-pas : un secteur va de 0 à 48.
            a.append(v); b.append((Double(t[j * 48 + k]) + Double(t[j * 48 + (48 - k) % 48])) / 2); w.append(Double(j) + 0.5)
        } }
        let sum = w.reduce(0, +), ma = zip(a, w).reduce(0) { $0 + $1.0 * $1.1 } / sum, mb = zip(b, w).reduce(0) { $0 + $1.0 * $1.1 } / sum
        var x = 0.0, y = 0.0, z = 0.0
        for i in a.indices { x += w[i] * (a[i] - ma) * (b[i] - mb); y += w[i] * (a[i] - ma) * (a[i] - ma); z += w[i] * (b[i] - mb) * (b[i] - mb) }
        return x / (y * z).squareRoot()
    }

    func testBenchesDrawAndNameTheirMode() async throws {
        let engine = try CymaticsEngine(roses: Self.data)
        for (s, name) in [(Subject.plate(867.1), (2, 1)), (.drum(343.3), (0, 2))] {
            let f = await engine.figure(s, size: 120), figure = try XCTUnwrap(f)
            XCTAssertEqual(figure.mode?.m, name.0); XCTAssertEqual(figure.mode?.n, name.1)
            XCTAssertEqual(figure.pixels[(60 * 120 + 60) * 4 + 3], 255); XCTAssertEqual(figure.pixels[3], 0, "coin transparent")
        }
        let water = await engine.figure(.water(62), size: 120)
        XCTAssertEqual(try XCTUnwrap(water?.wavelength), 0.0084, accuracy: 1e-4)
    }

    func testPitchNames() {
        XCTAssertEqual(Pitch.name(440).note, "La4"); XCTAssertEqual(Pitch.name(440).cents, 0)
        XCTAssertEqual(Pitch.name(261.6256).note, "Do4")
        XCTAssertEqual(Pitch.name(188).note, "Fa♯3"); XCTAssertEqual(Pitch.name(188).cents, 28)
    }

    func testTonePlaysTheRequestedNotesWithoutClipping() {
        var bank = ToneBank(rate: 44100)
        bank.play([(188, 1), (917, 0.5), (30000, 9)]) // 30 kHz : au-delà de ce que le son peut porter
        var out = [Float](repeating: 0, count: 44100)
        out.withUnsafeMutableBufferPointer { bank.render($0) }
        XCTAssertLessThanOrEqual(out.map(abs).max()!, Float(ToneBank.ceiling) + 1e-4)
        XCTAssertLessThan(abs(out[0]), 0.01, "départ en fondu")
        func strength(_ f: Double) -> Double {
            var x = 0.0, y = 0.0
            for (i, v) in out.enumerated().dropFirst(8820) { let a = 2 * .pi * f * Double(i) / 44100; x += Double(v) * cos(a); y += Double(v) * sin(a) }
            return 2 * hypot(x, y) / Double(out.count - 8820)
        }
        XCTAssertEqual(strength(188), 0.5 * 2 / 3, accuracy: 0.003); XCTAssertEqual(strength(917), 0.5 / 3, accuracy: 0.003)
        XCTAssertLessThan(strength(500), 0.002)
        // Une seule note qui glisse : pas de saut entre deux échantillons.
        bank = ToneBank(rate: 44100); bank.play([(400, 1)])
        var joined: [Float] = []
        for f in [400.0, 410, 420, 430] { bank.play([(f, 1)]); out.withUnsafeMutableBufferPointer { bank.render(.init(rebasing: $0[0..<2000])) }; joined += out[0..<2000] }
        XCTAssertLessThan(zip(joined, joined.dropFirst()).map { abs($0 - $1) }.max()!, 0.035)
        bank.play([])
        for _ in 0..<30 { out.withUnsafeMutableBufferPointer { bank.render(.init(rebasing: $0[0..<1000])) } }
        XCTAssertTrue(bank.isSilent); XCTAssertEqual(out[999], 0, accuracy: 1e-4)
    }
}
