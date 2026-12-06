import Foundation

struct EncodedPage {
    let data: Data
    let width: Int
    let height: Int
    let isGray: Bool
}

protocol BookWriter: AnyObject {
    func add(_ page: EncodedPage) throws
    /// Metadata is passed at the end so edits made during the batch are included.
    func finish(metadata: BookMetadata) throws
}

// MARK: - Helpers

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}

enum CRC32 {
    static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        table.withUnsafeBufferPointer { t in
            data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
                for b in buf { c = t[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
            }
        }
        return c ^ 0xFFFF_FFFF
    }
}

func xmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
}

// MARK: - ZIP (stored, no compression: images are already compressed)

final class ZipWriter {
    private let handle: FileHandle
    private var central = Data()
    private var entryCount: UInt16 = 0
    private var offset: UInt64 = 0
    private let dosTime: UInt16
    private let dosDate: UInt16

    init(url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let h = FileHandle(forWritingAtPath: url.path) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        handle = h
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let hour: Int = c.hour ?? 0, minute: Int = c.minute ?? 0, second: Int = c.second ?? 0
        let year: Int = max((c.year ?? 1980) - 1980, 0), month: Int = c.month ?? 1, day: Int = c.day ?? 1
        let t: Int = (hour << 11) | (minute << 5) | (second / 2)
        let d: Int = (year << 9) | (month << 5) | day
        dosTime = UInt16(truncatingIfNeeded: t)
        dosDate = UInt16(truncatingIfNeeded: d)
    }

    func add(name: String, data: Data) throws {
        let nameData = Data(name.utf8)
        let crc = CRC32.checksum(data)
        let size = UInt32(data.count)
        guard offset + UInt64(data.count) + 1024 < UInt64(UInt32.max), entryCount < UInt16.max else {
            throw CocoaError(.fileWriteOutOfSpace)  // > 4 GB would need ZIP64
        }

        var local = Data()
        local.appendLE(UInt32(0x0403_4B50))
        local.appendLE(UInt16(20))       // version needed
        local.appendLE(UInt16(0x0800))   // UTF-8 names
        local.appendLE(UInt16(0))        // stored
        local.appendLE(dosTime)
        local.appendLE(dosDate)
        local.appendLE(crc)
        local.appendLE(size)
        local.appendLE(size)
        local.appendLE(UInt16(nameData.count))
        local.appendLE(UInt16(0))
        local.append(nameData)

        var cd = Data()
        cd.appendLE(UInt32(0x0201_4B50))
        cd.appendLE(UInt16(20))          // version made by
        cd.appendLE(UInt16(20))          // version needed
        cd.appendLE(UInt16(0x0800))
        cd.appendLE(UInt16(0))
        cd.appendLE(dosTime)
        cd.appendLE(dosDate)
        cd.appendLE(crc)
        cd.appendLE(size)
        cd.appendLE(size)
        cd.appendLE(UInt16(nameData.count))
        cd.appendLE(UInt16(0))           // extra
        cd.appendLE(UInt16(0))           // comment
        cd.appendLE(UInt16(0))           // disk
        cd.appendLE(UInt16(0))           // internal attrs
        cd.appendLE(UInt32(0))           // external attrs
        cd.appendLE(UInt32(offset))
        cd.append(nameData)
        central.append(cd)

        try handle.write(contentsOf: local)
        try handle.write(contentsOf: data)
        offset += UInt64(local.count + data.count)
        entryCount += 1
    }

    func finish() throws {
        let cdOffset = UInt32(offset)
        var end = Data()
        end.appendLE(UInt32(0x0605_4B50))
        end.appendLE(UInt16(0))
        end.appendLE(UInt16(0))
        end.appendLE(entryCount)
        end.appendLE(entryCount)
        end.appendLE(UInt32(central.count))
        end.appendLE(cdOffset)
        end.appendLE(UInt16(0))
        try handle.write(contentsOf: central)
        try handle.write(contentsOf: end)
        try handle.close()
    }
}

// MARK: - CBZ

final class CBZWriter: BookWriter {
    private let zip: ZipWriter
    private let rtl: Bool
    private var index = 0

    init(url: URL, rtl: Bool) throws {
        zip = try ZipWriter(url: url)
        self.rtl = rtl
    }

    func add(_ page: EncodedPage) throws {
        index += 1
        try zip.add(name: String(format: "%04d.jpg", index), data: page.data)
    }

    func finish(metadata m: BookMetadata) throws {
        var fields: [(String, String)] = [("Title", m.effectiveTitle)]
        if !m.series.isEmpty { fields.append(("Series", m.series)) }
        if !m.volume.isEmpty { fields.append(("Number", m.volume)); fields.append(("Volume", m.volume)) }
        if !m.summary.isEmpty { fields.append(("Summary", m.summary)) }
        if !m.year.isEmpty { fields.append(("Year", m.year)) }
        if !m.writer.isEmpty { fields.append(("Writer", m.writer)) }
        if !m.artist.isEmpty { fields.append(("Penciller", m.artist)) }
        if !m.publisher.isEmpty { fields.append(("Publisher", m.publisher)) }
        if !m.genre.isEmpty { fields.append(("Genre", m.genre)) }
        if !m.language.isEmpty { fields.append(("LanguageISO", m.language)) }
        fields.append(("PageCount", String(index)))
        fields.append(("Manga", rtl ? "YesAndRightToLeft" : "Unknown"))
        fields.append(("Notes", "Converted with ComicPress"))
        let body = fields.map { "  <\($0.0)>\(xmlEscape($0.1))</\($0.0)>" }.joined(separator: "\n")
        let info = """
        <?xml version="1.0" encoding="utf-8"?>
        <ComicInfo xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
        \(body)
        </ComicInfo>
        """
        try zip.add(name: "ComicInfo.xml", data: Data(info.utf8))
        try zip.finish()
    }
}

// MARK: - EPUB 3 fixed layout

final class EPUBWriter: BookWriter {
    private let zip: ZipWriter
    private let rtl: Bool
    private var pages: [(name: String, width: Int, height: Int)] = []

    init(url: URL, rtl: Bool) throws {
        zip = try ZipWriter(url: url)
        self.rtl = rtl
        try zip.add(name: "mimetype", data: Data("application/epub+zip".utf8))
        let container = """
        <?xml version="1.0" encoding="UTF-8"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles>
            <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
          </rootfiles>
        </container>
        """
        try zip.add(name: "META-INF/container.xml", data: Data(container.utf8))
    }

    func add(_ page: EncodedPage) throws {
        let name = String(format: "p%04d", pages.count + 1)
        try zip.add(name: "OEBPS/images/\(name).jpg", data: page.data)
        let xhtml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head>
        <title>\(name)</title>
        <meta name="viewport" content="width=\(page.width), height=\(page.height)"/>
        <style>html,body{margin:0;padding:0;width:\(page.width)px;height:\(page.height)px;overflow:hidden;}img{display:block;width:\(page.width)px;height:\(page.height)px;}</style>
        </head>
        <body><img src="../images/\(name).jpg" alt=""/></body>
        </html>
        """
        try zip.add(name: "OEBPS/pages/\(name).xhtml", data: Data(xhtml.utf8))
        pages.append((name, page.width, page.height))
    }

    func finish(metadata m: BookMetadata) throws {
        let title = m.effectiveTitle
        let first = pages.first
        let nav = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title>\(xmlEscape(title))</title></head>
        <body>
        <nav epub:type="toc" id="toc"><ol><li><a href="pages/\(first?.name ?? "p0001").xhtml">\(xmlEscape(title))</a></li></ol></nav>
        </body>
        </html>
        """
        try zip.add(name: "OEBPS/nav.xhtml", data: Data(nav.utf8))
        let bookID = UUID().uuidString.lowercased()
        let ncx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
        <head><meta name="dtb:uid" content="urn:uuid:\(bookID)"/><meta name="dtb:depth" content="1"/>
        <meta name="dtb:totalPageCount" content="0"/><meta name="dtb:maxPageNumber" content="0"/></head>
        <docTitle><text>\(xmlEscape(title))</text></docTitle>
        <navMap><navPoint id="p1" playOrder="1"><navLabel><text>\(xmlEscape(title))</text></navLabel>
        <content src="pages/\(first?.name ?? "p0001").xhtml"/></navPoint></navMap>
        </ncx>
        """
        try zip.add(name: "OEBPS/toc.ncx", data: Data(ncx.utf8))

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        var manifest = "    <item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>\n"
        manifest += "    <item id=\"ncx\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>\n"
        var spine = ""
        for (i, p) in pages.enumerated() {
            let cover = i == 0 ? " properties=\"cover-image\"" : ""
            manifest += "    <item id=\"img_\(p.name)\" href=\"images/\(p.name).jpg\" media-type=\"image/jpeg\"\(cover)/>\n"
            manifest += "    <item id=\"\(p.name)\" href=\"pages/\(p.name).xhtml\" media-type=\"application/xhtml+xml\"/>\n"
            spine += "    <itemref idref=\"\(p.name)\"/>\n"
        }
        let opf = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="bookid" prefix="rendition: http://www.idpf.org/vocab/rendition/#">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="bookid">urn:uuid:\(bookID)</dc:identifier>
            <dc:title>\(xmlEscape(title))</dc:title>
            <dc:language>\(m.language.isEmpty ? "und" : xmlEscape(m.language))</dc:language>
        \(extraMetadata(m))
            <meta property="dcterms:modified">\(iso.string(from: Date()))</meta>
            <meta property="rendition:layout">pre-paginated</meta>
            <meta property="rendition:spread">none</meta>
            <meta property="rendition:orientation">portrait</meta>
            <meta name="cover" content="img_\(first?.name ?? "p0001")"/>
            <meta name="fixed-layout" content="true"/>
            <meta name="original-resolution" content="\(first?.width ?? 0)x\(first?.height ?? 0)"/>
            <meta name="book-type" content="comic"/>
            <meta name="zero-gutter" content="true"/>
            <meta name="zero-margin" content="true"/>
            <meta name="ke-border-color" content="#FFFFFF"/>
            <meta name="ke-border-width" content="0"/>
            <meta name="orientation-lock" content="portrait"/>
            <meta name="region-mag" content="false"/>
            <meta name="primary-writing-mode" content="\(rtl ? "horizontal-rl" : "horizontal-lr")"/>
          </metadata>
          <manifest>
        \(manifest)  </manifest>
          <spine toc="ncx" page-progression-direction="\(rtl ? "rtl" : "ltr")">
        \(spine)  </spine>
        </package>
        """
        try zip.add(name: "OEBPS/content.opf", data: Data(opf.utf8))
        try zip.finish()
    }

    private func extraMetadata(_ m: BookMetadata) -> String {
        var lines: [String] = []
        if !m.writer.isEmpty {
            lines.append("<dc:creator id=\"writer\">\(xmlEscape(m.writer))</dc:creator>")
            lines.append("<meta refines=\"#writer\" property=\"role\" scheme=\"marc:relators\">aut</meta>")
        }
        if !m.artist.isEmpty && m.artist != m.writer {
            lines.append("<dc:creator id=\"artist\">\(xmlEscape(m.artist))</dc:creator>")
            lines.append("<meta refines=\"#artist\" property=\"role\" scheme=\"marc:relators\">ill</meta>")
        }
        if !m.publisher.isEmpty { lines.append("<dc:publisher>\(xmlEscape(m.publisher))</dc:publisher>") }
        if !m.year.isEmpty { lines.append("<dc:date>\(xmlEscape(m.year))</dc:date>") }
        if !m.summary.isEmpty { lines.append("<dc:description>\(xmlEscape(m.summary))</dc:description>") }
        for g in m.genre.split(separator: ",") {
            let t = g.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { lines.append("<dc:subject>\(xmlEscape(t))</dc:subject>") }
        }
        if !m.series.isEmpty {
            lines.append("<meta property=\"belongs-to-collection\" id=\"series\">\(xmlEscape(m.series))</meta>")
            lines.append("<meta refines=\"#series\" property=\"collection-type\">series</meta>")
            if !m.volume.isEmpty {
                lines.append("<meta refines=\"#series\" property=\"group-position\">\(xmlEscape(m.volume))</meta>")
            }
            // calibre / Kobo / KOReader read these
            lines.append("<meta name=\"calibre:series\" content=\"\(xmlEscape(m.series))\"/>")
            if !m.volume.isEmpty {
                lines.append("<meta name=\"calibre:series_index\" content=\"\(xmlEscape(m.volume))\"/>")
            }
        }
        return lines.map { "    " + $0 }.joined(separator: "\n")
    }
}

// MARK: - PDF (JPEGs embedded directly with DCTDecode, no re-compression)

final class PDFWriter: BookWriter {
    private let handle: FileHandle
    private let rtl: Bool
    private var offset = 0
    private var objectOffsets: [Int: Int] = [:]
    private var pageIDs: [Int] = []
    private var nextID = 3  // 1 = catalog, 2 = pages
    private let dpi = 200.0

    init(url: URL, rtl: Bool) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil),
              let h = FileHandle(forWritingAtPath: url.path) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        handle = h
        self.rtl = rtl
        try write(Data([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31, 0x2E, 0x34, 0x0A, 0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A]))
    }

    private func write(_ d: Data) throws {
        try handle.write(contentsOf: d)
        offset += d.count
    }

    private func write(_ s: String) throws { try write(Data(s.utf8)) }

    private func begin(_ id: Int) throws {
        objectOffsets[id] = offset
        try write("\(id) 0 obj\n")
    }

    func add(_ page: EncodedPage) throws {
        let imgID = nextID, contentID = nextID + 1, pageID = nextID + 2
        nextID += 3
        let pw = Double(page.width) * 72 / dpi
        let ph = Double(page.height) * 72 / dpi

        try begin(imgID)
        try write("<< /Type /XObject /Subtype /Image /Width \(page.width) /Height \(page.height) /ColorSpace \(page.isGray ? "/DeviceGray" : "/DeviceRGB") /BitsPerComponent 8 /Filter /DCTDecode /Length \(page.data.count) >>\nstream\n")
        try write(page.data)
        try write("\nendstream\nendobj\n")

        let content = String(format: "q %.3f 0 0 %.3f 0 0 cm /Im0 Do Q", pw, ph)
        try begin(contentID)
        try write("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream\nendobj\n")

        try begin(pageID)
        try write(String(format: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 %.3f %.3f] ", pw, ph))
        try write("/Resources << /XObject << /Im0 \(imgID) 0 R >> >> /Contents \(contentID) 0 R >>\nendobj\n")
        pageIDs.append(pageID)
    }

    private func pdfTextString(_ s: String) -> String {
        var hex = "<FEFF"
        for unit in s.utf16 { hex += String(format: "%04X", unit) }
        return hex + ">"
    }

    func finish(metadata m: BookMetadata) throws {
        try begin(1)
        let prefs = rtl ? " /ViewerPreferences << /Direction /R2L >>" : ""
        try write("<< /Type /Catalog /Pages 2 0 R\(prefs) >>\nendobj\n")

        try begin(2)
        let kids = pageIDs.map { "\($0) 0 R" }.joined(separator: " ")
        try write("<< /Type /Pages /Kids [\(kids)] /Count \(pageIDs.count) >>\nendobj\n")

        let infoID = nextID
        try begin(infoID)
        var info = "<< /Title \(pdfTextString(m.effectiveTitle)) /Producer (ComicPress) /Creator (ComicPress)"
        let author = [m.writer, m.artist].filter { !$0.isEmpty }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        if !author.isEmpty { info += " /Author \(pdfTextString(author.joined(separator: ", ")))" }
        if !m.series.isEmpty {
            let subject = m.volume.isEmpty ? m.series : "\(m.series) #\(m.volume)"
            info += " /Subject \(pdfTextString(subject))"
        }
        let keywords = [m.genre, m.publisher].filter { !$0.isEmpty }.joined(separator: ", ")
        if !keywords.isEmpty { info += " /Keywords \(pdfTextString(keywords))" }
        try write(info + " >>\nendobj\n")

        let xrefOffset = offset
        var xref = "xref\n0 \(infoID + 1)\n0000000000 65535 f \n"
        for id in 1...infoID {
            xref += String(format: "%010d 00000 n \n", objectOffsets[id] ?? 0)
        }
        xref += "trailer\n<< /Size \(infoID + 1) /Root 1 0 R /Info \(infoID) 0 R >>\nstartxref\n\(xrefOffset)\n%%EOF\n"
        try write(xref)
        try handle.close()
    }
}

// MARK: - Plain folder of JPGs

final class FolderWriter: BookWriter {
    private let dir: URL
    private var index = 0

    init(url: URL) throws {
        dir = url
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func add(_ page: EncodedPage) throws {
        index += 1
        try page.data.write(to: dir.appendingPathComponent(String(format: "%04d.jpg", index)))
    }

    func finish(metadata: BookMetadata) throws {}
}
