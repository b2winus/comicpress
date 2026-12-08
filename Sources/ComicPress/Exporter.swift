import Foundation
import CoreGraphics

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return value
    }
    func cancel() {
        lock.lock(); value = true; lock.unlock()
    }
}

struct ExportSummary {
    var outputPages = 0
    var bytes: Int64 = 0
    var failedPages = 0
    var url: URL

    /// True when a size cap was set and the saved file is still larger than it.
    func isOverCap(_ settings: ProcessingSettings) -> Bool {
        settings.maxVolumeMB > 0 && bytes > Int64(settings.maxVolumeMB) * 1_000_000
    }
}

enum ExportDestination {
    /// Exactly this file (chosen in a save panel).
    case file(URL)
    /// A folder; the file name is decided when the book finishes, from the latest metadata.
    case folder(URL)
}

enum Exporter {
    static func baseName(for metadata: BookMetadata, sourceName: String, naming: FileNaming) -> String {
        var name: String
        switch naming {
        case .title:
            name = metadata.effectiveTitle
        case .seriesVolume:
            if metadata.series.isEmpty {
                name = metadata.effectiveTitle
            } else if let n = metadata.volumeNumber {
                let v = n == n.rounded() ? String(format: "%02d", Int(n)) : metadata.volume
                name = "\(metadata.series) v\(v)"
            } else if !metadata.volume.isEmpty {
                name = "\(metadata.series) \(metadata.volume)"
            } else {
                name = metadata.series
            }
        case .original:
            name = sourceName
        }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Untitled" : name
    }

    static func uniqueURL(base: String, ext: String?, in dir: URL) -> URL {
        func candidate(_ n: Int) -> URL {
            let name = n == 1 ? base : "\(base) (\(n))"
            if let ext {
                return dir.appendingPathComponent(name).appendingPathExtension(ext)
            }
            return dir.appendingPathComponent(name, isDirectory: true)
        }
        var n = 1
        while FileManager.default.fileExists(atPath: candidate(n).path) { n += 1 }
        return candidate(n)
    }

    static func makeWriter(_ format: ExportFormat, url: URL, rtl: Bool,
                           size: (Int, Int) = (480, 800), gray: Bool = false) throws -> BookWriter {
        switch format {
        case .cbz: return try CBZWriter(url: url, rtl: rtl)
        case .epub, .kepub: return try EPUBWriter(url: url, rtl: rtl)
        case .pdf: return try PDFWriter(url: url, rtl: rtl)
        case .kindle: return try AZW3Writer(url: url, rtl: rtl)
        case .mobi: return try EPUBWriter(url: url, rtl: rtl)  // turned into MOBI by kindlegen
        case .xtc: return try XTCWriter(url: url, rtl: rtl, width: size.0, height: size.1, gray: gray)
        case .folder: return try FolderWriter(url: url)
        }
    }

    /// Processes every page (in parallel batches, written in order) and writes the output.
    /// `metadata` is called once at the end, so edits made while the book was converting are kept.
    static func export(book: Book,
                       settings: ProcessingSettings,
                       to destination: ExportDestination,
                       metadata: () -> BookMetadata,
                       cancel: CancelFlag,
                       progress: @escaping (_ done: Int, _ total: Int, _ bytes: Int64) -> Void) throws -> ExportSummary {
        let fm = FileManager.default
        var settings = settings
        // Kindle fixed layout needs pages at the exact screen size.
        if settings.exportFormat.isKindle && settings.fitMode == .fit { settings.fitMode = .pad }
        // XTC pages are re-read and dithered to 1 bit, so keep the in-between JPEGs clean.
        if settings.exportFormat == .xtc {
            if settings.fitMode == .fit { settings.fitMode = .pad }
            settings.sizePreset = .custom
            settings.jpegQuality = 0.95
            settings.maxVolumeMB = 0
        }
        let kindle = settings.exportFormat == .mobi  // the kindlegen route
        if kindle {
            guard KindleGen.isAvailable else { throw KindleGen.KindleGenError.notInstalled }
        }
        let workURL: URL
        if kindle {
            let dir = Importer.tempRoot.appendingPathComponent("kindle-\(UUID().uuidString)", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            workURL = dir.appendingPathComponent("book.epub")
        } else {
            switch destination {
            case .file(let url):
                try? fm.removeItem(at: url)
                workURL = url
            case .folder(let dir):
                let ext = settings.outputExtension.map { "." + $0 } ?? ""
                workURL = dir.appendingPathComponent(".comicpress-\(UUID().uuidString)\(ext)")
            }
        }

        let pages = book.effectivePages(settings.coverMode)
        let profile = (settings.uniformTone || settings.autoCrop) ? ToneProfile.build(for: pages, settings: settings) : nil
        let writer = try makeWriter(settings.exportFormat, url: workURL, rtl: settings.readingDirection == .rtl,
                                    size: (settings.targetWidth, settings.targetHeight), gray: settings.xtcGray)
        var summary = ExportSummary(url: workURL)
        let total = pages.count
        let batch = max(2, ProcessInfo.processInfo.activeProcessorCount / max(1, settings.concurrentBooks))
        var start = 0
        // Size cap: each batch gets an equal share of what is left of the budget.
        let cap: Int64 = settings.maxVolumeMB > 0 ? Int64(settings.maxVolumeMB) * 1_000_000 : 0
        do {
            while start < total {
                if cancel.isCancelled { throw CancellationError() }
                let end = min(total, start + batch)
                var budget: Int? = nil
                if cap > 0 {
                    let left = max(0, cap - summary.bytes - 64_000)  // keep room for the container
                    budget = Int(left / Int64(total - start))
                }
                var results = [[EncodedPage]?](repeating: nil, count: end - start)
                let lock = NSLock()
                let first = start
                DispatchQueue.concurrentPerform(iterations: end - first) { k in
                    let encoded: [EncodedPage]? = autoreleasepool {
                        renderPage(pages[first + k], settings: settings, profile: profile, byteBudget: budget,
                                   isFirstPage: first + k == 0)
                    }
                    lock.lock()
                    results[k] = encoded
                    lock.unlock()
                }
                for r in results {
                    guard let pages = r else { summary.failedPages += 1; continue }
                    for p in pages { try writer.add(p); summary.bytes += Int64(p.data.count) }
                    summary.outputPages += pages.count
                }
                start = end
                progress(start, total, summary.bytes)
            }
            var meta = metadata()
            if settings.exportFormat.isKindle && settings.kindleSortTitle, let t = meta.kindleSortTitle {
                meta.title = t
            }
            // kindlegen rejects an unknown language ("und").
            if kindle && meta.language.isEmpty { meta.language = "en" }
            try writer.finish(metadata: meta)

            if kindle {
                let mobi = try KindleGen.convert(epub: workURL)
                // Mark it as a book (EBOK) with an ASIN so the Kindle shows its cover in the library.
                MobiFix.markAsBook(mobi)
                let finalURL: URL
                switch destination {
                case .file(let url):
                    try? fm.removeItem(at: url)
                    finalURL = url
                case .folder(let dir):
                    let base = baseName(for: meta, sourceName: book.sourceName, naming: settings.fileNaming)
                    finalURL = uniqueURL(base: base, ext: "mobi", in: dir)
                }
                try fm.moveItem(at: mobi, to: finalURL)
                try? fm.removeItem(at: workURL.deletingLastPathComponent())
                summary.url = finalURL
            } else if case .folder(let dir) = destination {
                let base = baseName(for: meta, sourceName: book.sourceName, naming: settings.fileNaming)
                let finalURL = uniqueURL(base: base, ext: settings.outputExtension, in: dir)
                try fm.moveItem(at: workURL, to: finalURL)
                summary.url = finalURL
            }
        } catch {
            try? fm.removeItem(at: kindle ? workURL.deletingLastPathComponent() : workURL)
            throw error
        }
        if let size = (try? fm.attributesOfItem(atPath: summary.url.path))?[.size] as? NSNumber {
            summary.bytes = size.int64Value
        }
        return summary
    }

    /// `byteBudget` (per source page) lowers the JPEG quality step by step until the page fits.
    static func renderPage(_ page: PageItem, settings: ProcessingSettings, profile: ToneProfile?,
                           byteBudget: Int? = nil, isFirstPage: Bool = false) -> [EncodedPage]? {
        guard let cg = PageLoader.image(for: page.source, settings: settings) else { return nil }
        let result = ImageProcessor.process(cg, settings: settings, profile: profile, isCover: page.isCover,
                                                isFirstPage: isFirstPage)
        let perImage = byteBudget.map { $0 / max(1, result.images.count) }
        let encoded = result.images.compactMap { img -> EncodedPage? in
            guard let data = encode(img, quality: settings.effectiveQuality, budget: perImage) else { return nil }
            return EncodedPage(data: data, width: img.width, height: img.height,
                               isGray: img.colorSpace?.model == .monochrome)
        }
        return encoded.isEmpty ? nil : encoded
    }

    static let minimumQuality = 0.35

    static func encode(_ img: CGImage, quality: Double, budget: Int?) -> Data? {
        var q = quality
        guard var data = ImageEncoder.jpeg(img, quality: q) else { return nil }
        if let budget {
            while data.count > budget && q > minimumQuality + 0.001 {
                // Estimate the step from how far over budget the page is.
                let over = Double(data.count) / Double(max(1, budget))
                q = max(minimumQuality, q - min(0.2, max(0.05, (over - 1) * 0.25)))
                guard let smaller = ImageEncoder.jpeg(img, quality: q) else { break }
                data = smaller
            }
        }
        return data
    }
}
