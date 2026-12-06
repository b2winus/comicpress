import Foundation

/// kindlegen marks sideloaded books as personal documents (no EXTH 501), so the Kindle files
/// them under "Docs" with a generic cover. Like Kindle Comic Converter, this adds
/// EXTH 501 = "EBOK" and an EXTH 113 ASIN to both headers of the dual MOBI/KF8 file.
/// The new EXTH records use the zero padding kindlegen leaves at the end of each header
/// record, so no other record moves. If anything looks unexpected, the file is left untouched.
enum MobiFix {
    @discardableResult
    static func markAsBook(_ url: URL) -> Bool {
        guard var d = try? Data(contentsOf: url), d.count > 78 + 8 else { return false }
        let asin = UUID().uuidString.lowercased()
        let numRecords = Int(u16(d, 76))
        guard numRecords > 1 else { return false }
        func recordRange(_ i: Int) -> Range<Int>? {
            guard i < numRecords else { return nil }
            let start = Int(u32(d, 78 + i * 8))
            let end = i + 1 < numRecords ? Int(u32(d, 78 + (i + 1) * 8)) : d.count
            return start < end && end <= d.count ? start..<end : nil
        }

        guard let r0 = recordRange(0) else { return false }
        var headerRecords = [0]
        if let kf8 = exthValue(d, record: r0, type: 121), kf8.count == 4 {
            let idx = Int(kf8.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self).bigEndian })
            if idx > 0, idx < numRecords, idx != 0xFFFF_FFFF { headerRecords.append(idx) }
        }

        var changed = false
        for i in headerRecords {
            guard let r = recordRange(i) else { continue }
            if patch(&d, record: r, asin: asin) { changed = true }
        }
        guard changed else { return false }
        return (try? d.write(to: url, options: .atomic)) != nil
    }

    // MARK: - Header patching

    private static func patch(_ d: inout Data, record r: Range<Int>, asin: String) -> Bool {
        let mobi = r.lowerBound + 16
        guard r.count > 16 + 0xE8, ascii(d, mobi, 4) == "MOBI" else { return false }
        let mobiLen = Int(u32(d, mobi + 4))
        let exthFlags = u32(d, mobi + 0x70)
        let exth = mobi + mobiLen
        guard exthFlags & 0x40 != 0, exth + 12 <= r.upperBound, ascii(d, exth, 4) == "EXTH" else { return false }

        var count = Int(u32(d, exth + 8))
        var p = exth + 12
        var has501 = false, has113 = false
        for _ in 0..<count {
            guard p + 8 <= r.upperBound else { return false }
            let type = u32(d, p), len = Int(u32(d, p + 4))
            guard len >= 8, p + len <= r.upperBound else { return false }
            if type == 501 {
                has501 = true
                if len == 12 { d.replaceSubrange((p + 8)..<(p + 12), with: Data("EBOK".utf8)) }
            }
            if type == 113 { has113 = true }
            p += len
        }
        let recordsEnd = p

        var insert = Data()
        if !has501 { insert.append(exthRecord(501, Data("EBOK".utf8))); count += 1 }
        if !has113 { insert.append(exthRecord(113, Data(asin.utf8))); count += 1 }
        guard !insert.isEmpty else { return true }
        while insert.count % 4 != 0 { insert.append(0) }  // keep 4-byte alignment

        // There must be enough zero padding at the end of the record to absorb the insert.
        let tail = (r.upperBound - insert.count)..<r.upperBound
        guard tail.lowerBound > recordsEnd, d[tail].allSatisfy({ $0 == 0 }) else { return false }

        let exthLen = Int(u32(d, exth + 4))
        let nameOffset = Int(u32(d, r.lowerBound + 0x54))
        d.removeSubrange(tail)
        d.insert(contentsOf: insert, at: recordsEnd)
        setU32(&d, exth + 4, UInt32(exthLen + insert.count))
        setU32(&d, exth + 8, UInt32(count))
        if nameOffset > recordsEnd - r.lowerBound {
            setU32(&d, r.lowerBound + 0x54, UInt32(nameOffset + insert.count))
        }
        return true
    }

    private static func exthValue(_ d: Data, record r: Range<Int>, type wanted: UInt32) -> Data? {
        let mobi = r.lowerBound + 16
        guard ascii(d, mobi, 4) == "MOBI" else { return nil }
        let exth = mobi + Int(u32(d, mobi + 4))
        guard exth + 12 <= r.upperBound, ascii(d, exth, 4) == "EXTH" else { return nil }
        var p = exth + 12
        for _ in 0..<Int(u32(d, exth + 8)) {
            guard p + 8 <= r.upperBound else { return nil }
            let type = u32(d, p), len = Int(u32(d, p + 4))
            guard len >= 8, p + len <= r.upperBound else { return nil }
            if type == wanted { return d.subdata(in: (p + 8)..<(p + len)) }
            p += len
        }
        return nil
    }

    private static func exthRecord(_ type: UInt32, _ value: Data) -> Data {
        var out = Data()
        var t = type.bigEndian, l = UInt32(8 + value.count).bigEndian
        withUnsafeBytes(of: &t) { out.append(contentsOf: $0) }
        withUnsafeBytes(of: &l) { out.append(contentsOf: $0) }
        out.append(value)
        return out
    }

    // MARK: - Big-endian helpers

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[d.startIndex + o]) << 8 | UInt16(d[d.startIndex + o + 1])
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(u16(d, o)) << 16 | UInt32(u16(d, o + 2))
    }

    private static func setU32(_ d: inout Data, _ o: Int, _ v: UInt32) {
        let b = [UInt8(v >> 24), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
        d.replaceSubrange((d.startIndex + o)..<(d.startIndex + o + 4), with: b)
    }

    private static func ascii(_ d: Data, _ o: Int, _ n: Int) -> String {
        guard o + n <= d.count else { return "" }
        return String(decoding: d[(d.startIndex + o)..<(d.startIndex + o + n)], as: UTF8.self)
    }
}
