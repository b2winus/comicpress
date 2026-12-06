import Foundation
import CoreGraphics
import ImageIO

/// Writes Xteink's native XTC book: a small container of XTG pages (1-bit, 480×800 on the X4).
///
/// Layout (all little-endian), as used by the Xteink firmware and open converters (cbz2xtc):
///   header 56 bytes  "XTC\0", version 0x0100, page count, read direction, flags, offsets
///   metadata 256 bytes  title 128 · author 64 · publisher 32 · language 16 · time · cover · chapters
///   page index  16 bytes per page: offset u64 · size u32 · width u16 · height u16
///   pages  XTG images: "XTG\0", width, height, colour mode 0, compression 0, data size,
///          8-byte checksum (0), then rows top to bottom, 8 pixels per byte, MSB = leftmost,
///          1 = white, 0 = black.
/// Pages are dithered (Floyd–Steinberg) so grey tones survive on the 1-bit screen.
final class XTCWriter: BookWriter {
    private let url: URL
    private let rtl: Bool
    private let width: Int
    private let height: Int
    private var pages: [Data] = []

    init(url: URL, rtl: Bool, width: Int, height: Int) throws {
        self.url = url
        self.rtl = rtl
        self.width = max(8, min(width, 4000))
        self.height = max(8, min(height, 4000))
    }

    func add(_ page: EncodedPage) throws {
        guard let src = CGImageSourceCreateWithData(page.data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        pages.append(Self.xtg(from: img, width: width, height: height))
    }

    func finish(metadata m: BookMetadata) throws {
        guard !pages.isEmpty else { throw CocoaError(.fileWriteUnknown) }
        let headerSize = 56, metaSize = 256, entrySize = 16
        let metaOffset = headerSize
        let indexOffset = metaOffset + metaSize
        let dataOffset = indexOffset + entrySize * pages.count

        var out = Data()
        out.reserveCapacity(dataOffset + pages.reduce(0) { $0 + $1.count })
        // Header
        out.appendLE(UInt32(0x0043_5458))          // "XTC\0"
        out.appendLE(UInt16(0x0100))               // version 1.0
        out.appendLE(UInt16(min(pages.count, Int(UInt16.max))))
        out.append(UInt8(rtl ? 1 : 0))                    // read direction: 0 LTR, 1 RTL
        out.append(UInt8(1))                            // has metadata
        out.append(UInt8(0))                       // has thumbnails
        out.append(UInt8(0))                       // has chapters
        out.appendLE(UInt32(0))                    // current page
        out.appendLE(UInt64(metaOffset))
        out.appendLE(UInt64(indexOffset))
        out.appendLE(UInt64(dataOffset))
        out.appendLE(UInt64(0))                    // thumbnails
        out.appendLE(UInt64(0))                    // chapters
        // Metadata
        out.append(Self.fixed(m.effectiveTitle, 128))
        out.append(Self.fixed([m.writer, m.artist].filter { !$0.isEmpty }.joined(separator: ", "), 64))
        out.append(Self.fixed(m.publisher.isEmpty ? "ComicPress" : m.publisher, 32))
        out.append(Self.fixed(m.language, 16))
        out.appendLE(UInt32(UInt32(clamping: Int(Date().timeIntervalSince1970))))
        out.appendLE(UInt16(0))                    // cover = first page
        out.appendLE(UInt16(0))                    // chapter count
        out.append(Data(count: 8))                 // reserved
        // Page index
        var offset = dataOffset
        for p in pages {
            out.appendLE(UInt64(offset))
            out.appendLE(UInt32(p.count))
            out.appendLE(UInt16(width))
            out.appendLE(UInt16(height))
            offset += p.count
        }
        for p in pages { out.append(p) }
        try out.write(to: url, options: .atomic)
    }

    /// UTF-8 text in a zero-filled field, cut on a character boundary and always zero-terminated.
    static func fixed(_ s: String, _ size: Int) -> Data {
        var bytes = Data()
        for ch in s {
            let b = Data(String(ch).utf8)
            if bytes.count + b.count > size - 1 { break }
            bytes.append(b)
        }
        bytes.append(Data(count: size - bytes.count))
        return bytes
    }

    /// One XTG page: the image centred on a white screen, dithered to black and white.
    static func xtg(from img: CGImage, width w: Int, height h: Int) -> Data {
        var gray = [UInt8](repeating: 255, count: w * h)
        gray.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            ctx.setFillColor(gray: 1, alpha: 1)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            let s = min(Double(w) / Double(img.width), Double(h) / Double(img.height))
            let dw = Double(img.width) * s, dh = Double(img.height) * s
            ctx.draw(img, in: CGRect(x: (Double(w) - dw) / 2, y: (Double(h) - dh) / 2, width: dw, height: dh))
        }
        // CGContext memory starts at the top row, as XTG expects.
        let bits = dither(gray, width: w, height: h)
        var d = Data()
        d.appendLE(UInt32(0x0047_5458))            // "XTG\0"
        d.appendLE(UInt16(w))
        d.appendLE(UInt16(h))
        d.append(UInt8(0))                         // monochrome
        d.append(UInt8(0))                         // no compression
        d.appendLE(UInt32(bits.count))
        d.append(Data(count: 8))                   // checksum (optional)
        d.append(contentsOf: bits)
        return d
    }

    /// Floyd–Steinberg error diffusion to 1 bit per pixel, packed MSB-first, 1 = white.
    static func dither(_ src: [UInt8], width w: Int, height h: Int) -> [UInt8] {
        let rowBytes = (w + 7) / 8
        var out = [UInt8](repeating: 0, count: rowBytes * h)
        var cur = [Int](repeating: 0, count: w + 2)
        var next = [Int](repeating: 0, count: w + 2)
        for y in 0..<h {
            for x in 0..<w { cur[x + 1] += Int(src[y * w + x]) * 16 }
            for x in 0..<w {
                let v = cur[x + 1]
                let white = v >= 128 * 16
                if white { out[y * rowBytes + x / 8] |= UInt8(0x80 >> (x % 8)) }
                let err = v - (white ? 255 * 16 : 0)
                cur[x + 2] += err * 7 / 16
                next[x] += err * 3 / 16
                next[x + 1] += err * 5 / 16
                next[x + 2] += err / 16
            }
            swap(&cur, &next)
            for i in next.indices { next[i] = 0 }
        }
        return out
    }
}
