import CoreImage
import ImageIO
import os
import Survey
import UIKit
import UniformTypeIdentifiers

/// Photos prises pendant un scan, écrites au fur et à mesure dans un dossier provisoire.
actor PhotoAlbum {
    /// L'image d'ARKit n'est lue que par cet album, une fois.
    nonisolated struct Held: @unchecked Sendable { let buffer: CVPixelBuffer }
    private let folder = URL.temporaryDirectory.appending(path: "photos-\(UUID())")
    private let context = CIContext(options: [.cacheIntermediates: false])
    private var files: [URL] = [], views: [Viewpoint] = []

    /// Nombre de photos gardées, celle-ci comprise.
    func add(_ h: Held, _ v: Viewpoint) -> Int {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let d = context.jpegRepresentation(of: CIImage(cvPixelBuffer: h.buffer), colorSpace: space, options: [CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): 0.88]) else { return views.count }
        return keep(d, v)
    }
    #if DEBUG
    func add(_ s: (view: Viewpoint, rgb: [UInt8])) -> Int { Pixels.jpeg(s.rgb, s.view.width, s.view.height).map { keep($0, s.view) } ?? views.count }
    #endif
    private func keep(_ d: Data, _ v: Viewpoint) -> Int {
        let u = folder.appending(path: "\(views.count).jpg")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try d.write(to: u, options: .completeFileProtection)
            files.append(u); views.append(v)
        } catch { Logger(subsystem: "com.carlitack.cyberwatch", category: "photos").error("Photo perdue : \(error.localizedDescription)") }
        return views.count
    }
    /// Les photos, tournées comme la surface.
    func close(turn: Float) -> (files: [URL], views: [Viewpoint]) { (files, views.map { $0.turned(turn) }) }
    func discard() { try? FileManager.default.removeItem(at: folder) }

    /// Ce qu'un scan interrompu et les anciens partages ont laissé.
    nonisolated static func sweep() {
        for u in (try? FileManager.default.contentsOfDirectory(at: URL.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where u.lastPathComponent.hasPrefix("photos-") || u.lastPathComponent == "Partages" { try? FileManager.default.removeItem(at: u) }
    }
}

/// Images en rouge, vert, bleu, ligne par ligne.
nonisolated enum Pixels {
    static func read(_ u: URL) -> (rgb: [UInt8], width: Int, height: Int)? {
        guard let s = CGImageSourceCreateWithURL(u as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(s, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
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
    static func jpeg(_ rgb: [UInt8], _ w: Int, _ h: Int) -> Data? {
        let out = NSMutableData()
        guard rgb.count == w * h * 3, let space = CGColorSpace(name: CGColorSpace.sRGB), let p = CGDataProvider(data: Data(rgb) as CFData),
              let i = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 24, bytesPerRow: w * 3, space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let d = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(d) ? out as Data : nil
    }
}

/// Pose les photos gardées avec un scan sur sa surface.
nonisolated enum Dresser {
    struct Unreadable: LocalizedError { var errorDescription: String? { "une photo est illisible" } }

    /// `isAligned` : les positions ont déjà été recalées, c'est une copie retouchée.
    static func dress(_ archive: SurveyArchive, _ c: Capture, _ skin: Skin, isAligned: Bool) throws {
        let id = c.id, views = archive.viewpoints(id)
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
        if !isAligned { painter.align(); try archive.save(painter.viewpoints(views), for: id) }
        var pages: [Data] = []
        let p = painter.paint(skin.lightened(tolerance: min(0.008, c.voxel * 0.8)), picture: { Pixels.read(archive.photo(id, $0))?.rgb ?? [] }, page: { _, rgb in let side = Int(Double(rgb.count / 3).squareRoot()); pages.append(Pixels.jpeg(rgb, side, side) ?? Data()) })
        guard pages.allSatisfy({ !$0.isEmpty }) else { throw CocoaError(.fileWriteUnknown) }
        try archive.save(p, pages: pages, for: id)
    }
}

extension SurveyModel {
    /// Range les photos d'un scan qui vient d'être gardé, puis les pose. Un échec laisse le scan en couleurs intact.
    func dress(_ c: Capture, _ skin: Skin, files: [URL], views: [Viewpoint]) async {
        await dress(c, skin, isAligned: false) { try $0.take(photos: files, views, for: c.id) }
    }
    /// Reprend une pose interrompue.
    func dress(_ c: Capture) async {
        let archive = archive
        do {
            let s = try await Task.detached(priority: .userInitiated) { try archive.loadSkin(c.id) }.value
            await dress(c, s, isAligned: archive.isRetouched(c.id)) { _ in }
        } catch { report(error.localizedDescription) }
    }
    /// Une copie retouchée reprend les photos de l'original.
    func dress(_ c: Capture, _ skin: Skin, from old: Capture, before: Skin) async {
        await dress(c, skin, isAligned: true) { a in try a.copyPhotos(from: old.id, to: c.id, before: a.decor(old.id) ?? before) }
    }
    private func dress(_ c: Capture, _ skin: Skin, isAligned: Bool, _ prepare: @escaping @Sendable (SurveyArchive) throws -> Void) async {
        let archive = archive
        do {
            try await Task.detached(priority: .userInitiated) { try prepare(archive); try Dresser.dress(archive, c, skin, isAligned: isAligned) }.value
            guard archive.hasPainting(c.id) else { return }
            let (p, images) = try await Self.painting(archive, c.id)
            if let t = SkinScene.thumbnail(p, images) { try archive.save(thumbnail: t, for: c.id) }
        } catch { report("Le scan en couleurs est gardé, mais ses photos n'ont pas pu être posées : \(error.localizedDescription). Vous pourrez recommencer depuis le scan.") }
    }
    /// L'habillage et ses images, décodées hors de l'écran.
    static func painting(_ archive: SurveyArchive, _ id: UUID) async throws -> (Painting, [UIImage]) {
        try await Task.detached(priority: .userInitiated) {
            let (p, pages) = try archive.painting(id), images = pages.compactMap { UIImage(data: $0)?.preparingForDisplay() }
            guard images.count == p.pages.count else { throw Dresser.Unreadable() }
            return (p, images)
        }.value
    }
    /// Fichier avec photos, écrit hors de l'écran : il peut peser quelques centaines de mégaoctets.
    func export(_ c: Capture, _ f: PhotoFormat) async -> ExportFile? {
        let archive = archive, safe = String(c.name.map { $0.isLetter || $0.isNumber || " ._-".contains($0) ? $0 : "-" }), url = ExportFile.folder.appending(path: safe + f.ending)
        do {
            try await Task.detached(priority: .userInitiated) { try archive.export(c.id, f, to: url) }.value
            return ExportFile(url: url)
        } catch { report(error.localizedDescription); return nil }
    }
}
