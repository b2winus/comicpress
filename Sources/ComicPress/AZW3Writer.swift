import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Writes a Kindle KF8 (AZW3) fixed-layout comic directly, without kindlegen.
///
/// The file is a PalmDB "BOOKMOBI" container:
///   record 0            PalmDOC + MOBI (version 8) header, EXTH metadata, full title
///   text records        the XHTML of every page, uncompressed, 4096 bytes per record
///   chunk index         INDX header + INDX records + CNCX (where each page's body goes)
///   skeleton index      INDX header + INDX records (one skeleton per page)
///   resources           page JPEGs, then a small cover thumbnail
///   FDST, FLIS, FCIS, EOF
///
/// Every page is one HTML file whose <body> holds a single full-screen image, with
/// the fixed-layout EXTH records (122 fixed-layout, 126 original-resolution, ...)
/// that make the Kindle show it edge to edge. EXTH 501 "EBOK" and 113 (ASIN) make a
/// sideloaded file appear as a book with its cover in the library.
final class AZW3Writer: BookWriter {
    private let url: URL
    private let rtl: Bool
    private let spoolURL: URL
    private let spool: FileHandle
    private var pages: [(offset: UInt64, length: Int, width: Int, height: Int)] = []
    private var spoolSize: UInt64 = 0

    private static let recordSize = 4096
    private static let null: UInt32 = 0xFFFF_FFFF

    init(url: URL, rtl: Bool) throws {
        self.url = url
        self.rtl = rtl
        let fm = FileManager.default
        try fm.createDirectory(at: Importer.tempRoot, withIntermediateDirectories: true)
        spoolURL = Importer.tempRoot.appendingPathComponent("azw3-\(UUID().uuidString).spool")
        guard fm.createFile(atPath: spoolURL.path, contents: nil),
              let h = FileHandle(forUpdatingAtPath: spoolURL.path) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: spoolURL.path])
        }
        spool = h
    }

    deinit {
        try? spool.close()
        try? FileManager.default.removeItem(at: spoolURL)
    }

    func add(_ page: EncodedPage) throws {
        try spool.write(contentsOf: page.data)
        pages.append((spoolSize, page.data.count, page.width, page.height))
        spoolSize += UInt64(page.data.count)
    }

    private func pageData(_ i: Int) throws -> Data {
        try spool.seek(toOffset: pages[i].offset)
        return try spool.read(upToCount: pages[i].length) ?? Data()
    }

    // MARK: - Finish

    func finish(metadata m: BookMetadata) throws {
        guard !pages.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let width = pages[0].width, height = pages[0].height

        // 1. Text: one skeleton + one chunk per page.
        var text = Data()
        var skels: [(name: String, start: Int, length: Int)] = []
        var chunks: [(insertPos: Int, selector: String, file: Int, start: Int, length: Int)] = []
        for (i, p) in pages.enumerated() {
            let bodyAid = Self.base32(i * 1_000_000)
            let divAid = Self.base32(i * 1_000_000 + 1)
            let head = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE html>\n"
                + "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(String(format: "p%04d", i + 1))</title>"
                + "<meta name=\"viewport\" content=\"width=\(p.width), height=\(p.height)\"/></head>"
                + "<body style=\"margin:0;padding:0;width:\(p.width)px;height:\(p.height)px;overflow:hidden;\" aid=\"\(bodyAid)\">"
            let tail = "</body></html>\n"
            // display:block and overflow:hidden (as in kindlegen's page CSS) keep the inline
            // image's line box from making the page a few pixels taller than the screen.
            let chunk = "<div style=\"text-align:center;top:0%;margin:0;padding:0;\" aid=\"\(divAid)\">"
                + "<img style=\"display:block;width:\(p.width)px;height:\(p.height)px;\" width=\"\(p.width)\" height=\"\(p.height)\" "
                + "src=\"kindle:embed:\(Self.base32(i + 1, digits: 4))?mime=image/jpeg\" alt=\"\"/></div>"
            let skeleton = Data((head + tail).utf8)
            let chunkData = Data(chunk.utf8)
            let start = text.count
            skels.append((String(format: "SKEL%010d", i), start, skeleton.count))
            chunks.append((start + head.utf8.count, "P-//*[@aid='\(bodyAid)']", i, 0, chunkData.count))
            text.append(skeleton)
            text.append(chunkData)
        }

        // 2. Text records (uncompressed). The markup is ASCII, so no character spans two
        //    records; each record ends with one trailing byte: 0 multibyte overlap bytes.
        var records: [Data] = [Data()]  // record 0 is filled in last
        var textBytes = 0
        var pos = 0
        while pos < text.count {
            let end = min(text.count, pos + Self.recordSize)
            var r = text.subdata(in: pos..<end)
            r.append(0)
            records.append(r)
            textBytes += r.count
            pos = end
        }
        let lastTextRecord = records.count - 1
        if textBytes % 4 != 0 { records.append(Data(count: textBytes % 4)) }
        let firstNonText = records.count

        // 3. Indices.
        let chunkIndex = records.count
        records += Self.chunkIndex(chunks)
        let skelIndex = records.count
        records += Self.skeletonIndex(skels)

        // 4. Resources: pages (written from the spool at the end), the RESC record, then the
        //    thumbnail, in kindlegen's order. RESC carries the EPUB 3 rendition metadata and
        //    the spine's page-progression-direction, which the Kindle reads for fixed layout.
        let firstResource = records.count
        let resc = Self.resc(pageCount: pages.count, rtl: rtl)
        let thumbnail = try Self.thumbnail(from: pageData(0))
        let resourceCount = pages.count + 1 + (thumbnail == nil ? 0 : 1)
        let afterResources = firstResource + resourceCount

        // 5. FDST, FLIS, FCIS, EOF
        var fdst = Data("FDST".utf8)
        fdst.be32(12); fdst.be32(1); fdst.be32(0); fdst.be32(UInt32(text.count))
        let fdstRecord = afterResources
        let flisRecord = afterResources + 1
        let fcisRecord = afterResources + 2
        var flis = Data("FLIS".utf8)
        flis.append(contentsOf: [0, 0, 0, 8, 0, 0x41, 0, 0, 0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0xFF,
                                 0, 1, 0, 3, 0, 0, 0, 3, 0, 0, 0, 1, 0xFF, 0xFF, 0xFF, 0xFF])
        var fcis = Data("FCIS".utf8)
        fcis.append(contentsOf: [0, 0, 0, 0x14, 0, 0, 0, 0x10, 0, 0, 0, 2, 0, 0, 0, 0])
        fcis.be32(UInt32(text.count))
        fcis.append(contentsOf: [0, 0, 0, 0, 0, 0, 0, 0x28, 0, 0, 0, 0, 0, 0, 0,
                                 0x28, 0, 0, 0, 8, 0, 1, 0, 1, 0, 0, 0, 0])
        let tailRecords = [fdst, flis, fcis, Data([0xE9, 0x8E, 0x0D, 0x0A])]

        // 6. Record 0.
        let title = m.effectiveTitle
        let exth = Self.exth(m, title: title, width: width, height: height, rtl: rtl,
                             rescOffset: pages.count,
                             thumbnailOffset: thumbnail == nil ? nil : pages.count + 1,
                             resourceCount: resourceCount)
        var r0 = Data()
        r0.be16(1)                          // no compression
        r0.be16(0)
        r0.be32(UInt32(text.count))
        r0.be16(UInt16(lastTextRecord))
        r0.be16(UInt16(Self.recordSize))
        r0.be16(0)                          // no encryption
        r0.be16(0)
        r0.append(Data("MOBI".utf8))
        r0.be32(264)                        // header length
        r0.be32(2)                          // book
        r0.be32(65001)                      // UTF-8
        r0.be32(UInt32.random(in: 1..<UInt32.max))
        r0.be32(8)                          // file version
        for _ in 0..<10 { r0.be32(Self.null) }  // orth, infl, 8 extra indices
        r0.be32(UInt32(firstNonText))
        let titleOffsetPos = r0.count
        r0.be32(0)                          // title offset (patched below)
        let titleData = Data(title.utf8)
        r0.be32(UInt32(titleData.count))
        r0.be32(Self.mobiLanguage(m.language))
        r0.be32(0); r0.be32(0)              // dictionary languages
        r0.be32(8)                          // min version
        r0.be32(UInt32(firstResource))
        r0.be32(0); r0.be32(0); r0.be32(0); r0.be32(0)  // huffman
        r0.be32(0x50)                       // EXTH present
        r0.append(Data(count: 32))
        r0.be32(Self.null)                  // unknown index
        r0.be32(Self.null); r0.be32(0); r0.be32(0); r0.be32(0)  // DRM
        r0.append(Data(count: 8))
        r0.be32(UInt32(fdstRecord)); r0.be32(1)
        r0.be32(UInt32(fcisRecord)); r0.be32(1)
        r0.be32(UInt32(flisRecord)); r0.be32(1)
        r0.append(Data(count: 8))
        r0.be32(Self.null); r0.be32(0)      // SRCS
        r0.append(Data(repeating: 0xFF, count: 8))
        r0.be32(1)                          // extra data flags: multibyte trailing byte
        r0.be32(Self.null)                  // NCX index (none)
        r0.be32(UInt32(chunkIndex))
        r0.be32(UInt32(skelIndex))
        r0.be32(Self.null)                  // DATP
        r0.be32(Self.null)                  // guide
        r0.append(Data(repeating: 0xFF, count: 4)); r0.append(Data(count: 4))
        r0.append(Data(repeating: 0xFF, count: 4)); r0.append(Data(count: 4))
        precondition(r0.count == 280, "MOBI header size")
        r0.append(exth)
        let titleOffset = UInt32(r0.count)
        r0.replaceSubrange(titleOffsetPos..<titleOffsetPos + 4, with: titleOffset.bigEndianBytes)
        r0.append(titleData)
        r0.append(Data(count: 8192))        // room for Amazon tools, as kindlegen leaves
        records[0] = r0

        // 7. Write the PalmDB.
        var sizes = records.map(\.count)
        sizes += pages.map(\.length)
        sizes.append(resc.count)
        if let t = thumbnail { sizes.append(t.count) }
        sizes += tailRecords.map(\.count)
        try writePDB(title: title, sizes: sizes, head: records, resc: resc, thumbnail: thumbnail, tail: tailRecords)
        try? spool.close()
        try? FileManager.default.removeItem(at: spoolURL)
    }

    private func writePDB(title: String, sizes: [Int], head: [Data], resc: Data, thumbnail: Data?, tail: [Data]) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        guard fm.createFile(atPath: url.path, contents: nil),
              let out = FileHandle(forWritingAtPath: url.path) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: url.path])
        }
        defer { try? out.close() }

        var h = Data()
        var name = Data(Self.asciiName(title).utf8.prefix(31))
        name.append(Data(count: 32 - name.count))
        h.append(name)
        let now = UInt32(Date().timeIntervalSince1970)
        h.be16(0); h.be16(0)
        h.be32(now); h.be32(now)
        h.be32(0); h.be32(0); h.be32(0); h.be32(0)
        h.append(Data("BOOKMOBI".utf8))
        let n = sizes.count
        h.be32(UInt32(2 * n - 1)); h.be32(0)
        h.be16(UInt16(n))
        var offset = h.count + 8 * n + 2
        for (i, size) in sizes.enumerated() {
            guard offset < Int(UInt32.max) else { throw CocoaError(.fileWriteOutOfSpace) }
            h.be32(UInt32(offset))
            h.append(0)
            h.append(contentsOf: UInt32(2 * i).bigEndianBytes.suffix(3))
            offset += size
        }
        h.append(contentsOf: [0, 0])
        try out.write(contentsOf: h)
        for r in head { try out.write(contentsOf: r) }
        for i in pages.indices { try out.write(contentsOf: try pageData(i)) }
        try out.write(contentsOf: resc)
        if let t = thumbnail { try out.write(contentsOf: t) }
        for r in tail { try out.write(contentsOf: r) }
    }

    // MARK: - EXTH

    private static func exth(_ m: BookMetadata, title: String, width: Int, height: Int, rtl: Bool,
                             rescOffset: Int, thumbnailOffset: Int?, resourceCount: Int) -> Data {
        var recs: [(UInt32, Data)] = []
        func str(_ code: UInt32, _ s: String) {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { recs.append((code, Data(t.utf8))) }
        }
        func int(_ code: UInt32, _ v: Int) { recs.append((code, UInt32(v).bigEndianBytes)) }

        var creators: [String] = []
        for c in [m.writer, m.artist] where !c.isEmpty && !creators.contains(c) { creators.append(c) }
        creators.forEach { str(100, $0) }
        str(101, m.publisher)
        str(103, m.summary)
        for g in m.genre.split(separator: ",") { str(105, String(g)) }
        let iso = ISO8601DateFormatter()
        str(106, m.year.isEmpty ? iso.string(from: Date()) : m.year)
        let asin = UUID().uuidString.lowercased()
        str(112, "comicpress:\(asin)")
        str(113, asin)
        str(501, "EBOK")
        str(503, title)
        str(524, m.language.isEmpty ? "en" : m.language)
        // Fixed layout
        str(122, "true")
        str(123, "comic")
        str(124, "portrait")
        str(126, "\(width)x\(height)")
        str(127, "true")
        str(128, "true")
        str(132, "false")
        str(525, rtl ? "horizontal-rl" : "horizontal-lr")
        str(527, rtl ? "rtl" : "ltr")
        // Creator: kindlegen 2.9 (some firmware checks these)
        int(204, 202); int(205, 2); int(206, 9); int(207, 0)
        str(535, "0730-890adc2")
        // Cover: the first page; thumbnail: the extra small image after the pages.
        int(201, 0)
        int(203, 0)
        if let t = thumbnailOffset { int(202, t) }
        int(125, resourceCount)
        // The RESC record: 129 as a kindle:embed URI (1-based), 131 as a resource index.
        str(129, "kindle:embed:\(base32(rescOffset + 1, digits: 4))")
        int(131, rescOffset)
        str(528, "true")

        var body = Data()
        for (code, data) in recs {
            body.be32(code)
            body.be32(UInt32(data.count + 8))
            body.append(data)
        }
        var out = Data("EXTH".utf8)
        out.be32(UInt32(body.count + 12))
        out.be32(UInt32(recs.count))
        out.append(body)
        out.append(Data(count: 4 - body.count % 4))  // always at least one byte, like kindlegen
        return out
    }

    // MARK: - Indices

    private struct Tag {
        let number: UInt8, valuesPerEntry: UInt8, mask: UInt8
    }

    private static func skeletonIndex(_ skels: [(name: String, start: Int, length: Int)]) -> [Data] {
        let tags = [Tag(number: 1, valuesPerEntry: 1, mask: 3), Tag(number: 6, valuesPerEntry: 2, mask: 12)]
        // kindlegen repeats every value twice.
        let entries = skels.map { s in
            (s.name, [[1, 1], [s.start, s.length, s.start, s.length]])
        }
        return index(tags: tags, entries: entries, cncx: [])
    }

    private static func chunkIndex(_ chunks: [(insertPos: Int, selector: String, file: Int, start: Int, length: Int)]) -> [Data] {
        // CNCX: the selector strings, each as <forward vwi length><utf-8>.
        var cncxRecords: [Data] = []
        var current = Data()
        var offsets: [String: Int] = [:]
        for c in chunks where offsets[c.selector] == nil {
            var raw = encint(c.selector.utf8.count)
            raw.append(Data(c.selector.utf8))
            if current.count + raw.count > 0x10000 - 1024 {
                cncxRecords.append(aligned(current))
                current = Data()
            }
            offsets[c.selector] = cncxRecords.count * 0x10000 + current.count
            current.append(raw)
        }
        if !current.isEmpty { cncxRecords.append(aligned(current)) }

        let tags = [Tag(number: 2, valuesPerEntry: 1, mask: 1), Tag(number: 3, valuesPerEntry: 1, mask: 2),
                    Tag(number: 4, valuesPerEntry: 1, mask: 4), Tag(number: 6, valuesPerEntry: 2, mask: 8)]
        let entries = chunks.enumerated().map { (seq, c) in
            (String(format: "%010d", c.insertPos),
             [[offsets[c.selector] ?? 0], [c.file], [seq], [c.start, c.length]])
        }
        return index(tags: tags, entries: entries, cncx: cncxRecords)
    }

    private static func shift(_ mask: UInt8) -> Int {
        var s = 0
        while s < 8 && (mask >> s) & 1 == 0 { s += 1 }
        return s
    }

    /// An INDX header record, the INDX records, then the CNCX records.
    private static func index(tags: [Tag], entries: [(String, [[Int]])], cncx: [Data]) -> [Data] {
        let headerLength = 192
        let limit = 0x10000 - headerLength - 1048

        var blocks: [Data] = [Data()], idxts: [Data] = [Data()], counts = [0], lastNames: [Data] = [Data()]
        for (name, values) in entries {
            let nameData = Data(name.utf8)
            var raw = Data([UInt8(nameData.count)])
            raw.append(nameData)
            var control: UInt8 = 0
            for (t, v) in zip(tags, values) {
                let n = v.count / Int(t.valuesPerEntry)
                control |= t.mask & UInt8(truncatingIfNeeded: n << shift(t.mask))
            }
            raw.append(control)
            for v in values { for x in v { raw.append(encint(x)) } }
            if blocks[blocks.count - 1].count + idxts[idxts.count - 1].count + raw.count + 2 > limit {
                blocks.append(Data()); idxts.append(Data()); counts.append(0); lastNames.append(Data())
            }
            let k = blocks.count - 1
            idxts[k].be16(UInt16(headerLength + blocks[k].count))
            blocks[k].append(raw)
            counts[k] += 1
            lastNames[k] = nameData
        }

        var indexRecords: [Data] = []
        for k in blocks.indices {
            let block = aligned(blocks[k])
            var idxt = Data("IDXT".utf8); idxt.append(idxts[k])
            idxt = aligned(idxt)
            var r = Data("INDX".utf8)
            r.be32(UInt32(headerLength))
            r.append(Data(count: 4))
            r.be32(1)                       // index record
            r.append(Data(count: 4))
            r.be32(UInt32(headerLength + block.count))
            r.be32(UInt32(counts[k]))
            r.append(Data(repeating: 0xFF, count: 8))
            r.append(Data(count: 156))
            r.append(block)
            r.append(idxt)
            indexRecords.append(r)
        }

        // TAGX
        var tagBytes = Data()
        for t in tags { tagBytes.append(contentsOf: [t.number, t.valuesPerEntry, t.mask, 0]) }
        tagBytes.append(contentsOf: [0, 0, 0, 1])
        var tagx = Data("TAGX".utf8)
        tagx.be32(UInt32(12 + tagBytes.count))
        tagx.be32(1)                        // control bytes per entry
        tagx.append(tagBytes)

        // Geometry: the last entry name and entry count of each index record.
        var geometry = Data()
        var idxt = Data("IDXT".utf8)
        var gpos = headerLength + tagx.count
        for k in blocks.indices {
            idxt.be16(UInt16(gpos))
            let start = geometry.count
            geometry.append(UInt8(lastNames[k].count))
            geometry.append(lastNames[k])
            geometry.be16(UInt16(counts[k]))
            gpos += geometry.count - start
        }
        let tagxA = aligned(tagx), geoA = aligned(geometry), idxtA = aligned(idxt)

        var h = Data("INDX".utf8)
        h.be32(UInt32(headerLength))
        h.append(Data(count: 8))
        h.be32(2)                           // type
        h.be32(UInt32(headerLength + tagxA.count + geoA.count))  // IDXT offset
        h.be32(UInt32(indexRecords.count))
        h.be32(65001)
        h.be32(null)
        h.be32(UInt32(entries.count))
        h.be32(0); h.be32(0); h.be32(0)     // ORDT, LIGT
        h.be32(UInt32(cncx.count))
        h.append(Data(count: 124))
        h.be32(UInt32(headerLength))        // TAGX offset
        h.append(Data(count: 8))
        precondition(h.count == headerLength, "INDX header size")
        h.append(tagxA); h.append(geoA); h.append(idxtA)

        return [aligned(h)] + indexRecords + cncx
    }

    // MARK: - Helpers

    /// Forward-encoded variable width integer: 7 bits per byte, big-endian, high bit set on the last byte.
    static func encint(_ value: Int) -> Data {
        var v = max(0, value)
        var bytes: [UInt8] = []
        repeat {
            bytes.append(UInt8(v & 0x7F))
            v >>= 7
        } while v > 0
        bytes[0] |= 0x80
        return Data(bytes.reversed())
    }

    private static func aligned(_ d: Data) -> Data {
        let extra = d.count % 4
        return extra == 0 ? d : d + Data(count: 4 - extra)
    }

    static func base32(_ n: Int, digits: Int = 0) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUV")
        var v = n
        var out: [Character] = []
        repeat {
            out.append(chars[v % 32])
            v /= 32
        } while v > 0
        while out.count < digits { out.append("0") }
        return String(out.reversed())
    }

    private static func asciiName(_ s: String) -> String {
        let folded = s.applyingTransform(.toLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? s
        let ascii = folded.unicodeScalars.map { $0.isASCII && $0.value >= 32 && $0 != " " ? Character($0) : "_" }
        let name = String(ascii)
        return name.isEmpty ? "ComicPress" : name
    }

    /// Windows LANGID primary language, as MOBI headers store it.
    private static func mobiLanguage(_ code: String) -> UInt32 {
        let map: [String: UInt32] = ["en": 0x09, "ko": 0x12, "ja": 0x11, "zh": 0x04, "fr": 0x0C, "es": 0x0A,
                                     "de": 0x07, "it": 0x10, "pt": 0x16, "ru": 0x19, "nl": 0x13]
        let primary = code.lowercased().split(separator: "-").first.map(String.init) ?? ""
        return map[primary] ?? 0x09
    }

    /// The RESC record as kindlegen writes it: "RESC", header length 16, version 1, the length
    /// of the "size=<base32 xml length>&version=1&type=1" string, that string, then the XML
    /// (EPUB 3 rendition metadata and a spine whose itemrefs name the skeletons), NUL padded.
    private static func resc(pageCount: Int, rtl: Bool) -> Data {
        let iso = ISO8601DateFormatter()
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
            + "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns=\"http://www.idpf.org/2007/opf\">"
            + "<meta property=\"dcterms:modified\">\(iso.string(from: Date()))</meta>"
            + "<meta property=\"rendition:layout\">pre-paginated</meta>"
            + "<meta property=\"rendition:spread\">none</meta>"
            + "<meta property=\"rendition:orientation\">portrait</meta>"
            + "</metadata>"
            + "<spine toc=\"ncx\" page-progression-direction=\"\(rtl ? "rtl" : "ltr")\">"
        for i in 0..<pageCount {
            xml += "<itemref idref=\(String(format: "\"p%04d\"", i + 1)) skelid=\"\(i)\"/>"
        }
        xml += "</spine>"
        let body = Data(xml.utf8)
        let query = Data("size=\(base32(body.count))&version=1&type=1".utf8)
        var r = Data("RESC".utf8)
        r.be32(16); r.be32(1); r.be32(UInt32(query.count))
        r.append(query)
        r.append(body)
        r.append(Data(count: 4 - r.count % 4))  // at least one NUL ends the XML
        return r
    }

    private static func thumbnail(from jpeg: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 470,
              ] as CFDictionary)
        else { return nil }
        return ImageEncoder.jpeg(img, quality: 0.8)
    }
}

extension Data {
    mutating func be16(_ v: UInt16) { append(contentsOf: [UInt8(v >> 8), UInt8(v & 0xFF)]) }
    mutating func be32(_ v: UInt32) { append(contentsOf: v.bigEndianBytes) }
}

extension UInt32 {
    var bigEndianBytes: Data {
        Data([UInt8(self >> 24), UInt8((self >> 16) & 0xFF), UInt8((self >> 8) & 0xFF), UInt8(self & 0xFF)])
    }
}
