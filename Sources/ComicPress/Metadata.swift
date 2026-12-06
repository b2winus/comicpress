import Foundation
import PDFKit

/// Per-volume metadata written into ComicInfo.xml (CBZ), the OPF (EPUB) and the PDF Info dictionary.
struct BookMetadata: Codable, Equatable {
    var title = ""
    var series = ""
    var volume = ""      // text, so "3.5" or "Extra" also work
    var writer = ""
    var artist = ""
    var publisher = ""
    var year = ""
    var language = ""    // ISO 639-1, e.g. "ko", "ja"
    var genre = ""
    var summary = ""

    /// Title used inside the file when the title field is empty.
    var effectiveTitle: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        if !t.isEmpty { return t }
        let s = series.trimmingCharacters(in: .whitespaces)
        let v = volume.trimmingCharacters(in: .whitespaces)
        if !s.isEmpty { return v.isEmpty ? s : "\(s) \(v)" }
        return "Untitled"
    }

    var volumeNumber: Double? { Double(volume.trimmingCharacters(in: .whitespaces)) }

    /// "Series 01" (plus the volume's own title when it adds something), so a Kindle library
    /// sorted by title lists the volumes in order. nil when there is no series and volume.
    var kindleSortTitle: String? {
        let s = series.trimmingCharacters(in: .whitespaces)
        let v = volume.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !v.isEmpty else { return nil }
        var number = v
        if let n = volumeNumber {
            number = n == n.rounded() ? String(format: "%02d", Int(n)) : String(format: "%04.1f", n)
        }
        var t = "\(s) \(number)"
        let own = title.trimmingCharacters(in: .whitespaces)
        if !own.isEmpty && !own.localizedCaseInsensitiveContains(s) { t += " - \(own)" }
        return t
    }

    /// Fill empty fields from another source.
    func filling(from other: BookMetadata) -> BookMetadata {
        var m = self
        if m.title.isEmpty { m.title = other.title }
        if m.series.isEmpty { m.series = other.series }
        if m.volume.isEmpty { m.volume = other.volume }
        if m.writer.isEmpty { m.writer = other.writer }
        if m.artist.isEmpty { m.artist = other.artist }
        if m.publisher.isEmpty { m.publisher = other.publisher }
        if m.year.isEmpty { m.year = other.year }
        if m.language.isEmpty { m.language = other.language }
        if m.genre.isEmpty { m.genre = other.genre }
        if m.summary.isEmpty { m.summary = other.summary }
        return m
    }
}

/// Thread-safe snapshot of every book's metadata, so exports running in the background
/// pick up edits the user makes while the batch is still running.
final class MetadataStore: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: BookMetadata] = [:]

    func set(_ m: BookMetadata, for id: UUID) {
        lock.lock(); items[id] = m; lock.unlock()
    }

    func get(_ id: UUID) -> BookMetadata? {
        lock.lock(); defer { lock.unlock() }
        return items[id]
    }

    func remove(_ id: UUID) {
        lock.lock(); items[id] = nil; lock.unlock()
    }
}

enum MetadataReader {
    // MARK: From file names

    /// "[Group] One Piece v03 (2001)" → series "One Piece", volume "3", year "2001".
    static func guess(fromFileName raw: String) -> BookMetadata {
        var m = BookMetadata()
        // File URLs give decomposed Unicode (NFD), where 권 is separate jamo: compose it first,
        // or Korean patterns and online searches do not match.
        let raw = raw.precomposedStringWithCanonicalMapping
        var name = raw.replacingOccurrences(of: "_", with: " ")
        if let y = Importer.matches(#"[\(\[]((?:19|20)\d{2})[\)\]]"#, in: name).first { m.year = y }
        // Drop bracketed tags such as [Scan Group] or (Digital).
        name = name.replacingOccurrences(of: #"\[[^\]]*\]|\([^\)]*\)|\{[^\}]*\}"#, with: " ", options: .regularExpression)
        name = name.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)

        let patterns = [
            #"(?i)^(.*?)[\s\-\.]*(?:\b(?:vol(?:ume)?\.?|v|tome|t\.)|#)\s*(\d+(?:\.\d+)?)\b"#,  // Vol. 3, v03, Tome 2
            #"^(.*?)\s*第\s*(\d+(?:\.\d+)?)\s*[巻卷권話]"#,                                    // 第3巻
            #"^(.*?)\s*(\d+(?:\.\d+)?)\s*(?:권|巻|卷|화)"#,                                     // 3권
            #"^(.*?)[\s\-]+(\d{1,3}(?:\.\d+)?)$"#,                                           // Name 03
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let match = re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
                  let sr = Range(match.range(at: 1), in: name),
                  let vr = Range(match.range(at: 2), in: name) else { continue }
            let series = name[sr].trimmingCharacters(in: CharacterSet(charactersIn: " -_.,"))
            guard !series.isEmpty else { continue }
            m.series = series
            let v = String(name[vr])
            if let n = Double(v) {
                m.volume = n == n.rounded() ? String(Int(n)) : v
            } else {
                m.volume = v
            }
            break
        }
        m.title = name.isEmpty ? raw : name
        return m
    }

    // MARK: ComicInfo.xml

    static func comicInfo(in folder: URL) -> BookMetadata? {
        guard let en = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return nil }
        for case let url as URL in en where url.lastPathComponent.lowercased() == "comicinfo.xml" {
            guard let xml = try? XMLDocument(contentsOf: url, options: []) else { continue }
            func v(_ tag: String) -> String {
                ((try? xml.nodes(forXPath: "//*[local-name()='\(tag)']"))?.first?.stringValue ?? "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var m = BookMetadata()
            m.title = v("Title")
            m.series = v("Series")
            m.volume = v("Volume").isEmpty ? v("Number") : v("Volume")
            m.writer = v("Writer")
            m.artist = v("Penciller")
            m.publisher = v("Publisher")
            m.year = v("Year")
            m.language = v("LanguageISO")
            m.genre = v("Genre")
            m.summary = v("Summary")
            return m
        }
        return nil
    }

    // MARK: EPUB OPF

    static func opf(_ xml: XMLDocument) -> BookMetadata {
        func dc(_ tag: String) -> String {
            ((try? xml.nodes(forXPath: "//*[local-name()='metadata']/*[local-name()='\(tag)']"))?.first?.stringValue ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        func meta(name: String) -> String {
            guard let nodes = try? xml.nodes(forXPath: "//*[local-name()='meta']") else { return "" }
            for case let el as XMLElement in nodes {
                if el.attribute(forName: "name")?.stringValue == name {
                    return el.attribute(forName: "content")?.stringValue ?? ""
                }
                if el.attribute(forName: "property")?.stringValue == name {
                    return el.stringValue ?? ""
                }
            }
            return ""
        }
        var m = BookMetadata()
        m.title = dc("title")
        m.writer = dc("creator")
        m.publisher = dc("publisher")
        m.language = String(dc("language").prefix(2))
        m.summary = dc("description")
        m.genre = dc("subject")
        let date = dc("date")
        if date.count >= 4 { m.year = String(date.prefix(4)) }
        m.series = meta(name: "calibre:series")
        if m.series.isEmpty { m.series = meta(name: "belongs-to-collection") }
        m.volume = meta(name: "calibre:series_index")
        if m.volume.isEmpty { m.volume = meta(name: "group-position") }
        if let n = Double(m.volume), n == n.rounded() { m.volume = String(Int(n)) }
        return m
    }

    // MARK: PDF

    static func pdf(_ doc: PDFDocument) -> BookMetadata {
        let attrs = doc.documentAttributes ?? [:]
        var m = BookMetadata()
        m.title = (attrs[PDFDocumentAttribute.titleAttribute] as? String) ?? ""
        m.writer = (attrs[PDFDocumentAttribute.authorAttribute] as? String) ?? ""
        m.series = (attrs[PDFDocumentAttribute.subjectAttribute] as? String) ?? ""
        return m
    }
}
