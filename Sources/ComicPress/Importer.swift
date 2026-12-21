import Foundation
import PDFKit
import CoreGraphics
import ImageIO

// MARK: - Model

enum PageSource: Hashable {
    case imageFile(URL)
    case pdfPage(URL, Int)
}

struct PageItem: Identifiable, Hashable {
    let id = UUID()
    let source: PageSource
    let label: String
    var isCover = false
}

enum BookStatus: Equatable {
    case idle
    case queued
    case processing(done: Int, total: Int, bytes: Int64)
    case done(URL, bytes: Int64)
    case failed(String)
    case cancelled
}

struct Book: Identifiable {
    let id = UUID()
    var sourceURL: URL
    var pages: [PageItem]
    var metadata: BookMetadata
    var status: BookStatus = .idle
    /// A cover downloaded from the internet (local file), used according to `CoverMode`.
    var onlineCover: URL?
    var onlineCoverPage: PageItem?

    /// Pages as they will be exported, with the online cover applied.
    func effectivePages(_ mode: CoverMode) -> [PageItem] {
        guard let cover = onlineCoverPage, mode != .keep else { return pages }
        switch mode {
        case .replace: return [cover] + pages.dropFirst()
        case .prepend: return [cover] + pages
        case .keep: return pages
        }
    }

    mutating func setOnlineCover(_ url: URL?) {
        onlineCover = url
        onlineCoverPage = url.map { PageItem(source: .imageFile($0), label: L("Online cover"), isCover: true) }
    }

    /// Original file name without extension.
    var sourceName: String { sourceURL.deletingPathExtension().lastPathComponent }
    var displayTitle: String { metadata.effectiveTitle }
}

enum ImportError: LocalizedError {
    case unsupported(String)
    case extractFailed(String)
    case noImages
    case unreadable
    case notFound

    var errorDescription: String? {
        switch self {
        case .unsupported(let ext): return L("Unsupported format (.%@)", ext)
        case .extractFailed(let msg): return L("Could not extract the archive: %@", msg)
        case .noImages: return L("No image pages were found")
        case .unreadable: return L("The file could not be opened")
        case .notFound: return L("File not found")
        }
    }
}

// MARK: - Loading page images

enum PageLoader {
    private static let pdfLock = NSLock()
    private static var pdfCache: [URL: PDFDocument] = [:]

    /// Long side used when rasterising PDF pages: enough headroom above the target screen.
    static func pdfRenderSize(for settings: ProcessingSettings) -> Int {
        let target = max(settings.targetWidth, settings.targetHeight)
        return min(4200, max(1800, Int(Double(target) * 1.5)))
    }

    static func image(for source: PageSource, settings: ProcessingSettings) -> CGImage? {
        switch source {
        case .imageFile(let url): return loadImage(url, maxPixel: 8000)
        case .pdfPage(let url, let index): return renderPDF(url, index: index, longSide: pdfRenderSize(for: settings))
        }
    }

    static func thumbnail(for source: PageSource, maxPixel: Int = 160) -> CGImage? {
        switch source {
        case .imageFile(let url): return loadImage(url, maxPixel: maxPixel)
        case .pdfPage(let url, let index): return renderPDF(url, index: index, longSide: maxPixel)
        }
    }

    static func loadImage(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any]
        let pw = props?[kCGImagePropertyPixelWidth] as? Int ?? maxPixel
        let ph = props?[kCGImagePropertyPixelHeight] as? Int ?? maxPixel
        let limit = max(1, min(maxPixel, max(pw, ph)))
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }

    static func renderPDF(_ url: URL, index: Int, longSide: Int) -> CGImage? {
        pdfLock.lock()
        defer { pdfLock.unlock() }
        let doc: PDFDocument
        if let cached = pdfCache[url] {
            doc = cached
        } else {
            guard let d = PDFDocument(url: url) else { return nil }
            pdfCache[url] = d
            doc = d
        }
        guard let page = doc.page(at: index) else { return nil }
        let box = page.bounds(for: .cropBox)
        var w = box.width, h = box.height
        if page.rotation % 180 != 0 { swap(&w, &h) }
        guard w > 0, h > 0 else { return nil }
        let scale = CGFloat(longSide) / max(w, h)
        let pw = max(1, Int((w * scale).rounded())), ph = max(1, Int((h * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pw, height: ph))
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)
        // draw(with:to:) places the box at the origin and applies the page rotation.
        page.draw(with: .cropBox, to: ctx)
        return ctx.makeImage()
    }

    static func forget(pdf url: URL) {
        pdfLock.lock()
        pdfCache[url] = nil
        pdfLock.unlock()
    }
}

// MARK: - Importing files

enum Importer {
    static let imageExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "tif", "tiff", "webp", "heic", "heif", "jp2", "avif",
    ]
    static let zipExtensions: Set<String> = ["cbz", "zip"]
    static let tarExtensions: Set<String> = ["cbr", "rar", "cb7", "7z", "cbt", "tar"]

    /// Scratch space of this process only, so two conversions running at once (the app and the
    /// command line, or two command lines) never delete each other's files.
    static var tempRoot: URL {
        sharedTemp.appendingPathComponent("p\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
    }

    private static var sharedTemp: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("ComicPress", isDirectory: true)
    }

    static func isImage(_ url: URL) -> Bool {
        imageExtensions.contains(url.pathExtension.lowercased())
    }

    static func importBooks(from urls: [URL]) -> (books: [Book], errors: [String]) {
        var books: [Book] = []
        var errors: [String] = []
        var looseImages: [URL] = []

        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
                errors.append("\(url.lastPathComponent): \(ImportError.notFound.localizedDescription)")
                continue
            }
            do {
                if isDir.boolValue {
                    books.append(try folderBook(url, source: url))
                } else if isImage(url) {
                    looseImages.append(url)
                } else {
                    books.append(try importFile(url))
                }
            } catch {
                errors.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }

        if !looseImages.isEmpty {
            looseImages.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            let parent = looseImages[0].deletingLastPathComponent()
            books.append(Book(sourceURL: parent,
                              pages: looseImages.map { PageItem(source: .imageFile($0), label: $0.lastPathComponent) },
                              metadata: MetadataReader.guess(fromFileName: parent.lastPathComponent)))
        }
        return (books, errors)
    }

    static func importFile(_ url: URL) throws -> Book {
        let ext = url.pathExtension.lowercased()
        let guessed = MetadataReader.guess(fromFileName: url.deletingPathExtension().lastPathComponent)

        if ext == "pdf" {
            guard let doc = PDFDocument(url: url) else { throw ImportError.unreadable }
            guard doc.pageCount > 0 else { throw ImportError.noImages }
            let pages = (0..<doc.pageCount).map { PageItem(source: .pdfPage(url, $0), label: L("Page %d", $0 + 1)) }
            var embedded = MetadataReader.pdf(doc)
            embedded.series = ""  // PDF "Subject" is rarely a series name
            return Book(sourceURL: url, pages: pages, metadata: mergedMetadata(embedded, guessed))
        }
        if zipExtensions.contains(ext) {
            let dir = try extract(url, builtInZip: true)
            return try folderBook(dir, source: url)
        }
        if tarExtensions.contains(ext) {
            let dir = try extract(url, builtInZip: false)
            return try folderBook(dir, source: url)
        }
        if ext == "epub" {
            let dir = try extract(url, builtInZip: true)
            let (images, embedded) = try epubImages(in: dir)
            guard !images.isEmpty else { throw ImportError.noImages }
            return Book(sourceURL: url,
                        pages: images.enumerated().map { PageItem(source: .imageFile($1), label: L("Page %d", $0 + 1)) },
                        metadata: mergedMetadata(embedded, guessed))
        }
        throw ImportError.unsupported(ext)
    }

    /// Embedded metadata wins; the file name fills the gaps. A title equal to the raw
    /// file name is dropped so series + volume can drive the display name.
    static func mergedMetadata(_ embedded: BookMetadata, _ guessed: BookMetadata) -> BookMetadata {
        var m = embedded.filling(from: guessed)
        if embedded.title.isEmpty && !m.series.isEmpty && !m.volume.isEmpty { m.title = "" }
        return m
    }

    static func folderBook(_ dir: URL, source: URL) throws -> Book {
        let images = imagesInFolder(dir)
        guard !images.isEmpty else { throw ImportError.noImages }
        let guessed = MetadataReader.guess(fromFileName: source.deletingPathExtension().lastPathComponent)
        let embedded = MetadataReader.comicInfo(in: dir) ?? BookMetadata()
        return Book(sourceURL: source,
                    pages: images.map { PageItem(source: .imageFile($0), label: $0.lastPathComponent) },
                    metadata: mergedMetadata(embedded, guessed))
    }

    static func imagesInFolder(_ dir: URL) -> [URL] {
        guard let en = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey],
                                                      options: [.skipsHiddenFiles]) else { return [] }
        var result: [URL] = []
        for case let url as URL in en {
            if url.path.contains("__MACOSX") { continue }
            if isImage(url) { result.append(url) }
        }
        result.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return result
    }

    // MARK: Archives

    static func extract(_ archive: URL, builtInZip: Bool) throws -> URL {
        let dest = tempRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        if builtInZip {
            // Built-in reader (no external tools: works inside the App Store sandbox).
            do {
                try ZipReader.extract(archive, to: dest)
            } catch {
                throw ImportError.extractFailed(error.localizedDescription)
            }
        } else {
            // macOS tar is bsdtar (libarchive): reads RAR, 7z and tar.
            try run("/usr/bin/tar", ["-xf", archive.path, "-C", dest.path])
        }
        return dest
    }

    static func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        try p.run()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 {
            let msg = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            throw ImportError.extractFailed(msg.isEmpty ? "exit \(p.terminationStatus)" : msg)
        }
    }

    /// Removes this process's scratch space, and any left behind by processes that have ended.
    static func cleanTemp() {
        let fm = FileManager.default
        try? fm.removeItem(at: tempRoot)
        for url in (try? fm.contentsOfDirectory(at: sharedTemp, includingPropertiesForKeys: nil)) ?? [] {
            let name = url.lastPathComponent
            if name.hasPrefix("p"), let pid = Int32(name.dropFirst()) {
                if kill(pid, 0) != 0 && errno == ESRCH { try? fm.removeItem(at: url) }
            } else {
                try? fm.removeItem(at: url)   // from older versions
            }
        }
    }

    // MARK: EPUB

    static func epubImages(in root: URL) throws -> ([URL], BookMetadata) {
        guard let container = try? String(contentsOf: root.appendingPathComponent("META-INF/container.xml"), encoding: .utf8) else {
            throw ImportError.unreadable
        }
        guard let opfRel = matches(#"full-path\s*=\s*"([^"]+)""#, in: container).first else {
            throw ImportError.unreadable
        }
        let opfURL = root.appendingPathComponent(opfRel)
        let opfDir = opfURL.deletingLastPathComponent()
        let xml = try XMLDocument(contentsOf: opfURL, options: [])
        let metadata = MetadataReader.opf(xml)

        var manifest: [String: (href: String, type: String)] = [:]
        for node in try xml.nodes(forXPath: "//*[local-name()='manifest']/*[local-name()='item']") {
            guard let el = node as? XMLElement,
                  let id = el.attribute(forName: "id")?.stringValue,
                  let href = el.attribute(forName: "href")?.stringValue else { continue }
            manifest[id] = (href, el.attribute(forName: "media-type")?.stringValue ?? "")
        }

        var result: [URL] = []
        var seen = Set<String>()
        func add(_ u: URL) {
            let path = u.standardizedFileURL.path
            guard !seen.contains(path), isImage(u), FileManager.default.fileExists(atPath: path) else { return }
            seen.insert(path)
            result.append(URL(fileURLWithPath: path))
        }

        let imgPattern = #"<(?:img|image)\b[^>]*?\s(?:src|xlink:href|href)\s*=\s*["']([^"']+)["']"#
        for node in try xml.nodes(forXPath: "//*[local-name()='spine']/*[local-name()='itemref']") {
            guard let el = node as? XMLElement,
                  let idref = el.attribute(forName: "idref")?.stringValue,
                  let item = manifest[idref] else { continue }
            let itemURL = resolve(item.href, base: opfDir)
            if item.type.hasPrefix("image/") { add(itemURL); continue }
            guard let html = try? String(contentsOf: itemURL, encoding: .utf8) else { continue }
            for ref in matches(imgPattern, in: html) {
                add(resolve(ref, base: itemURL.deletingLastPathComponent()))
            }
        }

        if result.isEmpty {
            let hrefs = manifest.values.filter { $0.type.hasPrefix("image/") }.map(\.href)
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            for h in hrefs { add(resolve(h, base: opfDir)) }
        }
        return (result, metadata)
    }

    static func resolve(_ href: String, base: URL) -> URL {
        var h = href
        if let i = h.firstIndex(of: "#") { h = String(h[..<i]) }
        h = h.removingPercentEncoding ?? h
        return base.appendingPathComponent(h).standardizedFileURL
    }

    static func matches(_ pattern: String, in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            m.numberOfRanges > 1 ? ns.substring(with: m.range(at: 1)) : nil
        }
    }
}
