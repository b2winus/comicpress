import Foundation
import Compression

/// Minimal ZIP extractor (stored + deflate) so CBZ/ZIP/EPUB need no external tools.
/// This keeps the app App Store / sandbox friendly.
enum ZipReader {
    enum ZipError: LocalizedError {
        case notZip, unsupported(String), corrupt
        var errorDescription: String? {
            switch self {
            case .notZip: return L("Not a ZIP archive")
            case .unsupported(let what): return L("Unsupported ZIP feature: %@", what)
            case .corrupt: return L("The archive is damaged")
            }
        }
    }

    private struct Entry {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let size: Int
        let localOffset: Int
    }

    static func extract(_ url: URL, to dest: URL) throws {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        let entries = try readCentralDirectory(data)
        let fm = FileManager.default
        let root = dest.standardizedFileURL.path
        for e in entries {
            // Zip-slip protection: never write outside dest.
            let clean = e.name.replacingOccurrences(of: "\\", with: "/")
            if clean.hasSuffix("/") { continue }
            let parts = clean.split(separator: "/").filter { $0 != "." && $0 != ".." && !$0.isEmpty }
            guard !parts.isEmpty else { continue }
            let out = parts.reduce(dest) { $0.appendingPathComponent(String($1)) }.standardizedFileURL
            guard out.path.hasPrefix(root) else { continue }
            if e.flags & 0x1 != 0 { throw ZipError.unsupported(L("encrypted file")) }

            let body = try entryData(e, in: data)
            try fm.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: out)
        }
    }

    private static func u16(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[d.startIndex + o]) | (UInt16(d[d.startIndex + o + 1]) << 8)
    }

    private static func u32(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(u16(d, o)) | (UInt32(u16(d, o + 2)) << 16)
    }

    private static func readCentralDirectory(_ d: Data) throws -> [Entry] {
        guard d.count >= 22 else { throw ZipError.notZip }
        // Find End Of Central Directory (scan back over a possible comment).
        var eocd = -1
        let minPos = max(0, d.count - 22 - 65_535)
        var p = d.count - 22
        while p >= minPos {
            if u32(d, p) == 0x0605_4B50 { eocd = p; break }
            p -= 1
        }
        guard eocd >= 0 else { throw ZipError.notZip }
        let count = Int(u16(d, eocd + 10))
        let cdOffset = Int(u32(d, eocd + 16))
        if cdOffset == 0xFFFF_FFFF || count == 0xFFFF { throw ZipError.unsupported("ZIP64") }

        var entries: [Entry] = []
        var o = cdOffset
        for _ in 0..<count {
            guard o + 46 <= d.count, u32(d, o) == 0x0201_4B50 else { throw ZipError.corrupt }
            let flags = u16(d, o + 8)
            let method = u16(d, o + 10)
            let csize = Int(u32(d, o + 20))
            let usize = Int(u32(d, o + 24))
            let nlen = Int(u16(d, o + 28))
            let xlen = Int(u16(d, o + 30))
            let clen = Int(u16(d, o + 32))
            let local = Int(u32(d, o + 42))
            guard o + 46 + nlen <= d.count else { throw ZipError.corrupt }
            let nameData = d.subdata(in: (d.startIndex + o + 46)..<(d.startIndex + o + 46 + nlen))
            entries.append(Entry(name: decodeName(nameData, utf8Flag: flags & 0x800 != 0),
                                 method: method, flags: flags,
                                 compressedSize: csize, size: usize, localOffset: local))
            o += 46 + nlen + xlen + clen
        }
        return entries
    }

    /// Names without the UTF-8 flag are often Korean (CP949) or Japanese (Shift-JIS) on Windows-made archives.
    private static func decodeName(_ data: Data, utf8Flag: Bool) -> String {
        if let s = String(data: data, encoding: .utf8) { return s }
        let candidates: [CFStringEncodings] = [.dosKorean, .shiftJIS, .GB_18030_2000, .big5]
        for c in candidates {
            let enc = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(c.rawValue)))
            if let s = String(data: data, encoding: enc) { return s }
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func entryData(_ e: Entry, in d: Data) throws -> Data {
        let o = e.localOffset
        guard o + 30 <= d.count, u32(d, o) == 0x0403_4B50 else { throw ZipError.corrupt }
        let start = o + 30 + Int(u16(d, o + 26)) + Int(u16(d, o + 28))
        guard start + e.compressedSize <= d.count else { throw ZipError.corrupt }
        let raw = d.subdata(in: (d.startIndex + start)..<(d.startIndex + start + e.compressedSize))
        switch e.method {
        case 0:
            return raw
        case 8:
            if e.size == 0 { return Data() }
            guard !raw.isEmpty else { throw ZipError.corrupt }
            var out = Data(count: e.size)
            let written = out.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
                raw.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                    compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                              src.bindMemory(to: UInt8.self).baseAddress!, raw.count,
                                              nil, COMPRESSION_ZLIB)
                }
            }
            guard written == e.size else { throw ZipError.corrupt }
            return out
        default:
            throw ZipError.unsupported(L("compression method %d", Int(e.method)))
        }
    }
}
