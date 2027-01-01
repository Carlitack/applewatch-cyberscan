import CoreImage
import ImageIO
import os
import Survey
import UIKit
import UniformTypeIdentifiers
import Vision

/// Photos prises pendant un scan, écrites au fur et à mesure dans son brouillon.
actor PhotoAlbum {
    /// L'image d'ARKit n'est lue que par cet album, une fois.
    nonisolated struct Held: @unchecked Sendable { let buffer: CVPixelBuffer }
    private let archive: SurveyArchive
    private let context = CIContext(options: [.cacheIntermediates: false])
    /// Positions, dans l'ordre des photos.
    private(set) var views: [Viewpoint]
    /// `views` : photos déjà dans le brouillon, à la reprise d'un scan.
    init(_ archive: SurveyArchive, views: [Viewpoint] = []) { self.archive = archive; self.views = views }

    /// Nombre de photos gardées, celle-ci comprise.
    func add(_ h: Held, _ v: Viewpoint) -> Int {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let d = context.jpegRepresentation(of: CIImage(cvPixelBuffer: h.buffer), colorSpace: space, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.88]) else { return views.count }
        return keep(d, v)
    }
    #if DEBUG
    func add(_ s: (view: Viewpoint, rgb: [UInt8])) -> Int { Pixels.jpeg(s.rgb, s.view.width, s.view.height).map { keep($0, s.view) } ?? views.count }
    #endif
    private func keep(_ d: Data, _ v: Viewpoint) -> Int {
        do {
            try d.write(to: archive.draftPhoto(views.count), options: .completeFileProtection)
            views.append(v)
        } catch { Logger(subsystem: "com.carlitack.cyberwatch", category: "photos").error("Photo perdue : \(error.localizedDescription)") }
        return views.count
    }

    /// Ce que les versions précédentes et les anciens partages ont laissé.
    nonisolated static func sweep() {
        for u in (try? FileManager.default.contentsOfDirectory(at: URL.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix("photos-") || u.lastPathComponent == "Partages" { try? FileManager.default.removeItem(at: u) }
    }
}

/// Images en rouge, vert, bleu, ligne par ligne.
nonisolated enum Pixels {
    static func read(_ u: URL) -> (rgb: [UInt8], width: Int, height: Int)? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return read(i)
    }
    static func read(_ i: CGImage) -> (rgb: [UInt8], width: Int, height: Int)? {
        let w = i.width, h = i.height
        var four = [UInt8](repeating: 0, count: w * h * 4)
        let isDrawn = four.withUnsafeMutableBytes { b -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard isDrawn else { return nil }
        return ([UInt8](unsafeUninitializedCapacity: w * h * 3) { out, n in
            four.withUnsafeBufferPointer { f in for i in 0..<(w * h) { out[i * 3] = f[i * 4]; out[i * 3 + 1] = f[i * 4 + 1]; out[i * 3 + 2] = f[i * 4 + 2] } }
            n = w * h * 3
        }, w, h)
    }
    /// Photo choisie par la personne : redressée, réduite à 2 400 points, sans l'endroit ni la date qu'elle portait.
    static func shrunk(_ d: Data, hidingFaces: Bool) throws -> Data? {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2400] as CFDictionary
        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, options), var p = read(i) else { return nil }
        if hidingFaces { Mosaic.hide(try Faces.find(i, turns: [0]), in: &p.rgb, width: p.width, height: p.height) }
        return jpeg(p.rgb, p.width, p.height)
    }
    static func jpeg(_ rgb: [UInt8], _ w: Int, _ h: Int) -> Data? {
        let out = NSMutableData()
        guard rgb.count == w * h * 3, let space = CGColorSpace(name: CGColorSpace.sRGB), let p = CGDataProvider(data: Data(rgb) as CFData),
              let i = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
}

/// Trouve les visages pour les cacher. Rien n'est reconnu ni gardé, et tout se passe sur l'iPhone.
nonisolated enum Faces {
    static let key = "cwHideFaces"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }
    /// `turns` : quarts de tour à essayer. Les photos d'un scan sont couchées quand l'iPhone est tenu debout.
    static func find(_ i: CGImage, turns: [Int] = [0, 1, 2, 3]) throws -> [Mosaic.Box] {
        let ways: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        var found: [Mosaic.Box] = []
        for q in turns {
            let r = VNDetectFaceRectanglesRequest()
            try VNImageRequestHandler(cgImage: i, orientation: ways[q]).perform([r])
            // Vision compte depuis le bas de l'image.
            for f in r.results ?? [] { let b = f.boundingBox; found.append(Mosaic.Box(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height).unturned(q)) }
        }
        return Mosaic.distinct(found)
    }
    /// Cache les visages des photos d'un scan, pour toujours. Donne leur nombre.
    static func hide(_ archive: SurveyArchive, _ id: UUID) throws -> Int {
        var n = 0
        for k in archive.viewpoints(id).indices {
            n += try autoreleasepool { () throws -> Int in
                let u = archive.photo(id, k)
                guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return 0 }
                let faces = try find(i)
                guard !faces.isEmpty, var p = Pixels.read(i) else { return 0 }
                Mosaic.hide(faces, in: &p.rgb, width: p.width, height: p.height)
                guard let d = Pixels.jpeg(p.rgb, p.width, p.height) else { throw Dresser.Unreadable() }
                // L'habillage montre encore ces visages : il part avant la première photo changée, et sera refait.
                try archive.forgetPainting(id)
                try archive.replace(photo: k, of: id, with: d)
                return faces.count
            }
        }
        return n
    }
}

/// Pose les photos gardées avec un scan sur sa surface.
nonisolated enum Dresser {
    struct Unreadable: LocalizedError { var errorDescription: String? { "une photo est illisible" } }

    /// Réglage automatique, d'après des copies réduites des pages.
    static func light(_ p: Painting, _ pages: [Data]) -> Finish {
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 512] as CFDictionary
        let small = pages.map { d -> (rgb: [UInt8], side: Int) in
            guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateThumbnailAtIndex(s, 0, options), let x = Pixels.read(i) else { return ([], 0) }
            return (x.rgb, x.width)
        }
        return Finish.automatic(p, pages: small)
    }
    /// Images de 4096 pixels au plus. Une grande pièce serrée dans quatre images y perd en netteté ; les iPhone qui ont la mémoire en prennent davantage.
    static var most: Int { let m = ProcessInfo.processInfo.physicalMemory; return m > 10_000_000_000 ? 8 : m > 7_000_000_000 ? 6 : 4 }
    /// `isAligned` : les positions ont déjà été recalées, c'est une copie retouchée.
    static func dress(_ archive: SurveyArchive, _ c: Capture, _ skin: Skin, isAligned: Bool) throws {
        let id = c.id, shape = c.shape, views = archive.viewpoints(id, shape)
        guard views.count >= Painter.few else { return }
        // Plusieurs photos ouvertes à la fois, mais jamais toutes : seule la petite copie reste en mémoire.
        let lock = OSAllocatedUnfairLock(initialState: [Photo?](repeating: nil, count: views.count))
        DispatchQueue.concurrentPerform(iterations: views.count) { i in
            guard let p = Pixels.read(archive.photo(id, i)), p.width == views[i].width, p.height == views[i].height else { return }
            var small = p.rgb.withUnsafeBufferPointer { Photo(camera: views[i].camera, width: p.width, height: p.height, rgb: $0) }
            small.gain = views[i].gain; small.lift = views[i].lift
            let made = small
            lock.withLock { $0[i] = made }
        }
        let photos = lock.withLock { $0.compactMap(\.self) }
        guard photos.count == views.count else { throw Unreadable() }
        let painter = Painter(archive.decor(id) ?? skin, photos: photos)
        try Task.checkCancellation()
        if !isAligned { painter.align(); try Task.checkCancellation(); try archive.save(painter.viewpoints(views), for: id, shape) }
        var pages: [Data] = []
        let p = painter.paint(skin.lightened(tolerance: min(0.008, c.voxel * 0.8)), most: most, picture: { Pixels.read(archive.photo(id, $0))?.rgb ?? [] }, page: { _, rgb in let side = Int(Double(rgb.count / 3).squareRoot()); pages.append(Pixels.jpeg(rgb, side, side) ?? Data()) })
        guard pages.allSatisfy({ !$0.isEmpty }) else { throw CocoaError(.fileWriteUnknown) }
        try Task.checkCancellation()
        try archive.save(p, pages: pages, for: id, shape)
    }
}

extension SurveyModel {
    /// Pose les photos d'un scan qui vient d'être gardé. Un échec laisse le scan en couleurs intact.
    func dress(_ c: Capture, _ skin: Skin) async { await dress(c, skin, isAligned: false) { _ in } }
    /// Reprend une pose interrompue.
    func dress(_ c: Capture) async {
        let archive = archive
        do {
            let s = try await Task.detached(priority: .userInitiated) { try archive.loadSkin(c.id, c.shape) }.value
            await dress(c, s, isAligned: archive.isRetouched(c.id)) { _ in }
        } catch { report(error.localizedDescription) }
    }
    /// Améliore seul un scan gardé par une version plus ancienne, ou dont la pose s'est arrêtée : surface complétée, puis photos reposées.
    /// Vrai si le scan a changé. Un nouveau scan l'interrompt ; il reprendra à la prochaine ouverture.
    func improve(_ c: Capture) async -> Bool {
        guard improving == nil, archive.awaitsCraft(c) else { return false }
        let archive = archive, t = Task.detached(priority: .userInitiated) { () throws -> Capture? in
            try archive.note(craft: c, isDone: false)
            let card = try archive.complete(c)
            try Task.checkCancellation()
            try Dresser.dress(archive, c, archive.loadSkin(c.id, c.shape), isAligned: archive.isRetouched(c.id))
            return card
        }
        improving = t
        defer { improving = nil }
        do {
            // La fiche a pu changer entre-temps, avec un nouveau nom : seules ses dimensions suivent.
            if let card = try await t.value, let i = captures.firstIndex(where: { $0.id == c.id }), captures[i].shape == card.shape {
                var now = captures[i]
                now.size = card.size; now.area = card.area; now.points = card.points
                try archive.save(now)
                captures[i] = now
            }
            guard capture(c.id) != nil else { return false }
            let d = try await Self.painting(archive, c)
            if let p = SkinScene.thumbnail(d.painting, d.images, c.finish ?? d.finish) { try archive.save(thumbnail: p, for: c.id) }
            try archive.note(craft: c, isDone: true)
            return true
        } catch is CancellationError { archive.forgetCraft(c) }
        catch { Logger(subsystem: "com.carlitack.cyberwatch", category: "scan").error("Scan non amélioré : \(error.localizedDescription)") }
        return false
    }
    func stopImproving() async { improving?.cancel(); _ = await improving?.result }
    /// Une copie retouchée reprend les photos de l'original.
    /// `veils` : parties privées. Leurs pixels sont recouverts avant que la photo entre dans la copie.
    func dress(_ c: Capture, _ skin: Skin, from old: Capture, before: Skin, hiding veils: [Veil] = []) async {
        await dress(c, skin, isAligned: true) { a in
            let whole = a.decor(old.id, old.shape) ?? before
            guard !veils.isEmpty else { return try a.copyPhotos(from: old.id, old.shape, to: c.id, before: whole) }
            let bare = whole.veiled(veils)
            try a.copyPhotos(from: old.id, old.shape, to: c.id, before: whole.screened(veils)) { i, v in
                guard Veil.mayShow(veils, v) else { return nil }
                // Une photo illisible ne passe pas telle quelle : on ne sait pas ce qu'elle montre.
                guard var p = Pixels.read(a.photo(old.id, i)), p.width == v.width, p.height == v.height else { throw Dresser.Unreadable() }
                guard Veil.hide(veils, in: &p.rgb, view: v, behind: bare) else { return nil }
                guard let d = Pixels.jpeg(p.rgb, p.width, p.height) else { throw Dresser.Unreadable() }
                return d
            }
        }
    }
    /// Cache les visages, puis repose les photos si le scan était déjà habillé. Vide en cas d'échec.
    func hideFaces(_ c: Capture) async -> Int? {
        // Une pose lancée avant le floutage remettrait les visages.
        await stopImproving()
        let archive = archive, wasDressed = archive.hasPainting(c.id, c.shape)
        do {
            let n = try await Task.detached(priority: .userInitiated) { try Faces.hide(archive, c.id) }.value
            if n > 0, wasDressed {
                let s = try await Task.detached(priority: .userInitiated) { try archive.loadSkin(c.id, c.shape) }.value
                await dress(c, s, isAligned: true) { _ in }
            }
            return n
        } catch { report("Les visages n'ont pas tous pu être floutés : \(error.localizedDescription). Recommencez depuis le scan."); return nil }
    }
    private func dress(_ c: Capture, _ skin: Skin, isAligned: Bool, _ prepare: @escaping @Sendable (SurveyArchive) throws -> Void) async {
        let archive = archive
        do {
            try await Task.detached(priority: .userInitiated) { try prepare(archive); try Dresser.dress(archive, c, skin, isAligned: isAligned) }.value
            guard archive.hasPainting(c.id, c.shape) else { return }
            try? archive.note(craft: c, isDone: true)
            let d = try await Self.painting(archive, c)
            if let t = SkinScene.thumbnail(d.painting, d.images, c.finish ?? d.finish) { try archive.save(thumbnail: t, for: c.id) }
        } catch { report("Le scan en couleurs est gardé, mais ses photos n'ont pas pu être posées : \(error.localizedDescription). Vous pourrez recommencer depuis le scan.") }
    }
    /// Une classe, et pas un simple groupe de valeurs : rendu tel quel par une fonction asynchrone, ce groupe fait réserver
    /// trop peu de mémoire au compilateur de Xcode 26.6, et l'app se ferme. `Scripts/async-frames.py` le vérifie.
    nonisolated final class Dressing: Sendable {
        let painting: Painting, images: [UIImage], finish: Finish
        init(_ painting: Painting, _ images: [UIImage], _ finish: Finish) { self.painting = painting; self.images = images; self.finish = finish }
    }
    /// L'habillage et ses images, décodées hors de l'écran.
    /// Le réglage automatique de la lumière vient avec.
    static func painting(_ archive: SurveyArchive, _ c: Capture) async throws -> Dressing {
        try await Task.detached(priority: .userInitiated) {
            let (p, pages) = try archive.painting(c.id, c.shape), images = pages.compactMap { UIImage(data: $0)?.preparingForDisplay() }
            guard images.count == p.pages.count else { throw Dresser.Unreadable() }
            return Dressing(p, images, Dresser.light(p, pages))
        }.value
    }
    /// Fichier avec photos, écrit hors de l'écran : il peut peser quelques centaines de mégaoctets.
    func export(_ c: Capture, _ f: PhotoFormat) async -> ExportFile? {
        let archive = archive, safe = String(c.name.map { $0.isLetter || $0.isNumber || " ._-".contains($0) ? $0 : "-" }), url = ExportFile.folder.appending(path: safe + f.ending)
        do {
            try await Task.detached(priority: .userInitiated) { 
                try archive.export(c, f, to: url) { p, pages in
                    let finish = c.finish ?? Dresser.light(p, pages)
                    return finish.isOriginal ? pages : try pages.map { d in
                        guard let s = CGImageSourceCreateWithData(d as CFData, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, nil), var x = Pixels.read(i) else { throw Dresser.Unreadable() }
                        finish.develop(&x.rgb)
                        guard let out = Pixels.jpeg(x.rgb, x.width, x.height) else { throw Dresser.Unreadable() }
                        return out
                    }
                }
            }.value
            return ExportFile(url: url)
        } catch { report(error.localizedDescription); return nil }
    }
}
