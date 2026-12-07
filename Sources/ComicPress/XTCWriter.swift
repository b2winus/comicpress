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
///
/// With `gray`, the file is XTCH instead: the same container ("XTCH") holding XTH pages with
/// 4 grey levels. XTH data is two bit planes (high bit plane first), each scanned column by
/// column from the right edge to the left, 8 vertical pixels per byte with the MSB on top.
/// Pixel value = (bit1 << 1) | bit2: 0 white, 1 dark grey, 2 light grey, 3 black.
/// (Layout as read by the CrossPoint firmware, lib/Xtc and XtcReaderActivity.)
final class XTCWriter: BookWriter {
    private let url: URL
    private let rtl: Bool
    private let width: Int
    private let height: Int
    private let gray: Bool
    private var pages: [Data] = []

    init(url: URL, rtl: Bool, width: Int, height: Int, gray: Bool = false) throws {
        self.url = url
        self.rtl = rtl
        self.gray = gray
        self.width = max(8, min(width, 4000))
        self.height = max(8, min(height, 4000))
    }

    func add(_ page: EncodedPage) throws {
        guard let src = CGImageSourceCreateWithData(page.data as CFData, nil),
              let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        pages.append(gray ? Self.xth(from: img, width: width, height: height)
                          : Self.xtg(from: img, width: width, height: height))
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
        out.appendLE(UInt32(gray ? 0x4843_5458 : 0x0043_5458))   // "XTCH" or "XTC\0"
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

    /// The image centred on a white w×h screen as 8-bit grey, top row first.
    /// Near-white paper and near-black ink are snapped to pure white and black, so dithering
    /// doesn't sprinkle dots over the background or eat into letter strokes.
    static func render(_ img: CGImage, width w: Int, height h: Int) -> [UInt8] {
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
        for i in gray.indices {
            if gray[i] >= 236 { gray[i] = 255 } else if gray[i] <= 24 { gray[i] = 0 }
        }
        return gray
    }

    /// One XTG page: the image centred on a white screen, dithered to black and white.
    static func xtg(from img: CGImage, width w: Int, height h: Int) -> Data {
        // CGContext memory starts at the top row, as XTG expects.
        let bits = dither(render(img, width: w, height: h), width: w, height: h)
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

    /// One XTH page: 4 grey levels, dithered, packed in two column-major bit planes.
    static func xth(from img: CGImage, width w: Int, height h: Int) -> Data {
        let levels = dither4(render(img, width: w, height: h), width: w, height: h)
        let colBytes = (h + 7) / 8
        let planeSize = w * colBytes
        var data = [UInt8](repeating: 0, count: planeSize * 2)
        // Grey level 0 black … 3 white  →  XTH value 3 black, 1 dark, 2 light, 0 white.
        let code: [UInt8] = [3, 1, 2, 0]
        for y in 0..<h {
            let row = y * w
            let byteInCol = y / 8
            let bit = UInt8(0x80 >> (y % 8))
            for x in 0..<w {
                let v = code[Int(levels[row + x])]
                guard v != 0 else { continue }
                let i = (w - 1 - x) * colBytes + byteInCol
                if v & 2 != 0 { data[i] |= bit }
                if v & 1 != 0 { data[planeSize + i] |= bit }
            }
        }
        var d = Data()
        d.appendLE(UInt32(0x0048_5458))            // "XTH\0"
        d.appendLE(UInt16(w))
        d.appendLE(UInt16(h))
        d.append(UInt8(0))
        d.append(UInt8(0))                         // no compression
        d.appendLE(UInt32(data.count))
        d.append(Data(count: 8))                   // checksum (optional)
        d.append(contentsOf: data)
        return d
    }

    /// Floyd–Steinberg error diffusion to 4 evenly spaced grey levels (0 black … 3 white).
    static func dither4(_ src: [UInt8], width w: Int, height h: Int) -> [UInt8] {
        var out = [UInt8](repeating: 3, count: w * h)
        var cur = [Int](repeating: 0, count: w + 2)
        var next = [Int](repeating: 0, count: w + 2)
        let step = 85 * 16
        for y in 0..<h {
            for x in 0..<w { cur[x + 1] += Int(src[y * w + x]) * 16 }
            for x in 0..<w {
                let v = cur[x + 1]
                let level = max(0, min(3, (v + step / 2) / step))
                out[y * w + x] = UInt8(level)
                let err = v - level * step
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

    /// What the reader will show: the page as dithered black and white, or 4 greys.
    static func simulate(_ img: CGImage, width w: Int, height h: Int, gray: Bool) -> CGImage? {
        let src = render(img, width: w, height: h)
        var px = [UInt8](repeating: 255, count: w * h)
        if gray {
            let lv = dither4(src, width: w, height: h)
            for i in px.indices { px[i] = lv[i] * 85 }
        } else {
            let bits = dither(src, width: w, height: h)
            let rowBytes = (w + 7) / 8
            for y in 0..<h {
                for x in 0..<w where bits[y * rowBytes + x / 8] & UInt8(0x80 >> (x % 8)) == 0 { px[y * w + x] = 0 }
            }
        }
        guard let provider = CGDataProvider(data: Data(px) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
