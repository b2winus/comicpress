import Foundation
import CoreGraphics
import Vision

/// Splits a comic page into reading-order pieces for small upright screens (Xteink X4).
///
/// 1. Panel tiers are found from white horizontal gutters, panels inside a tier from white
///    vertical gutters. Tiers go top to bottom; panels right to left for manga.
/// 2. Slivers (narrower than 20% of the page) join their neighbour; consecutive panels
///    join while the pair still shows big enough; a wide panel that would show small is cut
///    into two overlapping halves (first half first).
/// 3. Consecutive pieces are stacked on one screen at a common scale while they fit, so
///    short wide pieces don't leave the screen half empty.
/// When no clear panel layout is found (borderless art), the page becomes an overlapping 2×2 grid.
///
/// All rectangles are in the analysed sample's pixels, origin top-left.
enum PanelSplitter {
    struct Rect { var x0, y0, x1, y1: Double
        /// For lettering: estimated size of one letter (0 = unknown, use the box).
        var letter = 0.0
        /// For lettering: a single glyph from the shape heuristic rather than a recognised line.
        var glyph = false
        var w: Double { x1 - x0 }
        var h: Double { y1 - y0 }
        func union(_ o: Rect) -> Rect { Rect(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1)) }
    }
    /// One screen: pieces stacked top to bottom, each with its own scale (screen px per sample px).
    struct Screen { var pieces: [(rect: Rect, scale: Double)]; var height: Double }

    /// How big panels are shown, relative to the whole page fitted to the screen. About 2–4
    /// screens per page: panels are joined while they still show 1.4× bigger, only panels that
    /// would show smaller than the whole page are halved, and nothing is enlarged past 1.8×.
    static let targetZoom = 1.4
    static let maxZoom = 1.8

    /// Runs of `true` at least `minLen` long, as half-open ranges.
    private static func runs(_ m: [Bool], minLen: Int) -> [(Int, Int)] {
        var out: [(Int, Int)] = []
        var start: Int?
        for i in 0...m.count {
            let v = i < m.count && m[i]
            if v, start == nil { start = i }
            if !v, let s = start { if i - s >= minLen { out.append((s, i)) }; start = nil }
        }
        return out
    }

    /// Content ranges of an ink profile: gutters are lines with almost no ink; gaps shorter
    /// than `minGap` count as content, ranges shorter than `minContent` are dropped.
    private static func contentRuns(_ ink: [Double], minContent: Int, minGap: Int) -> [(Int, Int)] {
        let gutter = ink.map { $0 < 0.012 }
        var content = gutter.map { !$0 }
        for (a, b) in runs(gutter, minLen: 1) where b - a < minGap && a > 0 && b < ink.count {
            for i in a..<b { content[i] = true }
        }
        return runs(content, minLen: minContent)
    }

    /// Median grey of the page's outer edge: its paper (or dark background) colour.
    static func pageBackground(lum: [UInt8], width w: Int, height h: Int) -> Int {
        let m = max(2, min(w, h) / 50)
        var hist = [Int](repeating: 0, count: 256), n = 0
        for y in 0..<h {
            let edgeRow = y < m || y >= h - m
            for x in 0..<w where edgeRow || x < m || x >= w - m { hist[Int(lum[y * w + x])] += 1; n += 1 }
        }
        var acc = 0
        for v in 0..<256 { acc += hist[v]; if acc * 2 >= n { return v } }
        return 255
    }

    /// Panels per tier, in reading order.
    static func panels(lum: [UInt8], width w: Int, height h: Int, rtl: Bool) -> [[Rect]] {
        guard w > 8, h > 8 else { return [] }
        // Ink is whatever differs from the page background. Most pages are white paper with
        // white gutters, but some (flashbacks, some scans) have dark gutters around the panels.
        let bg = pageBackground(lum: lum, width: w, height: h)
        let ink: [Bool] = bg < 128 ? lum.map { abs(Int($0) - bg) > 40 } : lum.map { $0 < 160 }
        func rowInk(_ y0: Int, _ y1: Int, _ x0: Int, _ x1: Int) -> [Double] {
            (y0..<y1).map { y in
                var n = 0
                for x in x0..<x1 where ink[y * w + x] { n += 1 }
                return Double(n) / Double(max(1, x1 - x0))
            }
        }
        func colInk(_ y0: Int, _ y1: Int, _ x0: Int, _ x1: Int) -> [Double] {
            (x0..<x1).map { x in
                var n = 0
                for y in y0..<y1 where ink[y * w + x] { n += 1 }
                return Double(n) / Double(max(1, y1 - y0))
            }
        }
        let tiers = contentRuns(rowInk(0, h, 0, w), minContent: Int(Double(h) * 0.04), minGap: max(2, Int(Double(h) * 0.006)))
        var result: [[Rect]] = []
        for (y0, y1) in tiers {
            let cols = contentRuns(colInk(y0, y1, 0, w), minContent: Int(Double(w) * 0.08), minGap: max(2, Int(Double(w) * 0.006)))
            var tier: [Rect] = []
            for (x0, x1) in cols {
                // Tighten the panel to its own content height.
                let rows = contentRuns(rowInk(y0, y1, x0, x1), minContent: 2, minGap: 2)
                let ty0 = y0 + (rows.first?.0 ?? 0), ty1 = y0 + (rows.last?.1 ?? (y1 - y0))
                // A column can hold panels stacked on gutters of their own: split it again.
                let sub = ty1 - ty0 > h * 15 / 100
                    ? contentRuns(rowInk(ty0, ty1, x0, x1), minContent: Int(Double(h) * 0.04), minGap: max(2, Int(Double(h) * 0.006)))
                    : []
                if sub.count > 1 {
                    for (a, b) in sub {
                        let cc = contentRuns(colInk(ty0 + a, ty0 + b, x0, x1), minContent: 2, minGap: 2)
                        let sx0 = x0 + (cc.first?.0 ?? 0), sx1 = x0 + (cc.last?.1 ?? (x1 - x0))
                        tier.append(Rect(x0: Double(sx0), y0: Double(ty0 + a), x1: Double(sx1), y1: Double(ty0 + b)))
                    }
                } else {
                    tier.append(Rect(x0: Double(x0), y0: Double(ty0), x1: Double(x1), y1: Double(ty1)))
                }
            }
            if !tier.isEmpty { result.append(rtl ? Array(tier.reversed()) : tier) }
        }
        return result
    }

    /// Reading-order pieces of a page, each to be shown on its own (or stacked) on screen.
    static func pieces(lum: [UInt8], width w: Int, height h: Int, rtl: Bool, screen: (Double, Double)) -> [Rect] {
        let W = Double(w), H = Double(h)
        let (sw, sh) = screen
        func zoom(_ r: Rect) -> Double { min(sw / r.w, sh / r.h) / (sw / W) }
        let tiers = panels(lum: lum, width: w, height: h, rtl: rtl)
        let count = tiers.reduce(0) { $0 + $1.count }
        let area = tiers.joined().reduce(0) { $0 + $1.w * $1.h }
        if count <= 1 || area < 0.45 * W * H {
            // No clear panels: overlapping 2×2 grid.
            let cw = W * 0.54, ch = H * 0.54
            let right: (Double, Double) = (W - cw, W), left: (Double, Double) = (0, cw)
            let cols: [(Double, Double)] = rtl ? [right, left] : [left, right]
            let rows: [(Double, Double)] = [(0, ch), (H - ch, H)]
            var grid: [Rect] = []
            for r in rows {
                for c in cols { grid.append(Rect(x0: c.0, y0: r.0, x1: c.1, y1: r.1)) }
            }
            return grid
        }
        let padX = W * 0.012, padY = H * 0.012
        var out: [Rect] = []
        for var tier in tiers {
            // Slivers join a neighbour.
            var i = 0
            while tier.count > 1 && i < tier.count {
                if tier[i].w < 0.2 * W {
                    let j = i > 0 ? i - 1 : i + 1
                    tier[min(i, j)] = tier[i].union(tier[j])
                    tier.remove(at: max(i, j))
                    i = 0
                    continue
                }
                i += 1
            }
            // Neighbours join while the pair still reads big enough.
            var merged: [Rect] = []
            for p in tier {
                if let q = merged.last, zoom(q.union(p)) >= targetZoom {
                    merged[merged.count - 1] = q.union(p)
                } else {
                    merged.append(p)
                }
            }
            for m in merged {
                let r = Rect(x0: max(0, m.x0 - padX), y0: max(0, m.y0 - padY),
                             x1: min(W, m.x1 + padX), y1: min(H, m.y1 + padY))
                if zoom(r) < targetZoom / 1.35 && r.w > 0.45 * W {
                    // Wide panel: two halves overlapping by 10%, first-read half first.
                    let half = r.w / 2 + r.w * 0.05
                    let a = Rect(x0: r.x1 - half, y0: r.y0, x1: r.x1, y1: r.y1)
                    let b = Rect(x0: r.x0, y0: r.y0, x1: r.x0 + half, y1: r.y1)
                    out += rtl ? [a, b] : [b, a]
                } else {
                    out.append(r)
                }
            }
        }
        return out
    }

    // MARK: Whole images

    /// True when the page is one big picture with (almost) no dialogue, such as a title page
    /// or a splash illustration, even with a title, a caption or a short balloon on it. Those
    /// stay whole on small screens instead of being cut up.
    /// A big picture is one panel filling most of the page with no straight frame lines
    /// inside; dialogue is found as clusters of small dark glyphs on white (speech balloons,
    /// caption boxes). Loud sound effects are big and don't count as dialogue.
    static func isSingleImage(lum: [UInt8], width w: Int, height h: Int, letters: [Rect]? = nil) -> Bool {
        guard w > 16, h > 16 else { return false }
        let tiers = panels(lum: lum, width: w, height: h, rtl: false)
        let all = Array(tiers.joined())
        let biggest = all.map { $0.w * $0.h }.max() ?? 0
        guard all.count <= 1 || biggest >= 0.7 * Double(w * h) else { return false }
        if all.count == 0 { return true }   // blank or nearly blank page
        let frames = frameLines(lum: lum, width: w, height: h, transposed: false)
                   + frameLines(lum: lum, width: w, height: h, transposed: true)
        guard frames <= 2 else { return false }
        if let letters {
            // Dialogue: lines of normal-sized lettering (big titles and sound effects don't
            // count). A little is fine (a title, a caption, one short balloon); about six
            // loose glyphs make one line.
            let small = letters.filter { letterSize($0) < 0.04 * Double(h) }
            let lines = Double(small.filter { !$0.glyph }.count) + Double(small.filter { $0.glyph }.count) / 6
            return lines <= 3
        }
        return textGlyphs(lum: lum, width: w, height: h) <= 2
    }

    /// Straight dark lines longer than 35% of the page with white on one side: panel borders.
    /// The outer 6% (page frame) is ignored.
    static func frameLines(lum: [UInt8], width w: Int, height h: Int, transposed: Bool) -> Int {
        let (n, len) = transposed ? (w, h) : (h, w)
        func at(_ line: Int, _ i: Int) -> UInt8 { transposed ? lum[i * w + line] : lum[line * w + i] }
        let margin = Int(Double(n) * 0.06)
        guard n - margin > margin else { return 0 }
        var groups = 0
        var lastHit = -10
        for line in margin..<(n - margin) {
            var best = 0, bestStart = 0, cur = 0
            for i in 0..<len {
                if at(line, i) < 110 { cur += 1; if cur > best { best = cur; bestStart = i - cur + 1 } } else { cur = 0 }
            }
            guard Double(best) >= 0.35 * Double(len) else { continue }
            func lightFraction(_ l: Int) -> Double {
                var k = 0
                for i in bestStart..<(bestStart + best) where at(l, i) > 200 { k += 1 }
                return Double(k) / Double(best)
            }
            guard max(lightFraction(max(0, line - 4)), lightFraction(min(n - 1, line + 4))) > 0.6 else { continue }
            if line - lastHit > 3 { groups += 1 }
            lastHit = line
        }
        return groups
    }

    /// Small dark shapes sitting on white that have at least two similar-sized neighbours:
    /// lettering. Ink is slightly thickened first so the strokes of one syllable join up.
    static func textGlyphBoxes(lum: [UInt8], width w: Int, height h: Int) -> [Rect] {
        var ink = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w where lum[y * w + x] < 128 {
                ink[y * w + x] = true
                if x > 0 { ink[y * w + x - 1] = true }
                if x < w - 1 { ink[y * w + x + 1] = true }
                if y > 0 { ink[(y - 1) * w + x] = true }
                if y < h - 1 { ink[(y + 1) * w + x] = true }
            }
        }
        // Connected components (4-neighbour) with their bounding boxes.
        var seen = [Bool](repeating: false, count: w * h)
        var boxes: [(x0: Int, y0: Int, x1: Int, y1: Int)] = []
        var stack: [Int] = []
        let H = Double(h)
        for start in 0..<(w * h) where ink[start] && !seen[start] {
            seen[start] = true
            stack.append(start)
            var x0 = w, y0 = h, x1 = 0, y1 = 0
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                x0 = min(x0, x); x1 = max(x1, x + 1); y0 = min(y0, y); y1 = max(y1, y + 1)
                if x > 0, ink[i - 1], !seen[i - 1] { seen[i - 1] = true; stack.append(i - 1) }
                if x < w - 1, ink[i + 1], !seen[i + 1] { seen[i + 1] = true; stack.append(i + 1) }
                if y > 0, ink[i - w], !seen[i - w] { seen[i - w] = true; stack.append(i - w) }
                if y < h - 1, ink[i + w], !seen[i + w] { seen[i + w] = true; stack.append(i + w) }
            }
            let gh = Double(y1 - y0), gw = Double(x1 - x0)
            guard gh >= 0.008 * H, gh <= 0.035 * H, gw <= 0.10 * H else { continue }
            let pad = max(2, (y1 - y0) / 2)
            let px0 = max(0, x0 - pad), px1 = min(w, x1 + pad), py0 = max(0, y0 - pad), py1 = min(h, y1 + pad)
            var white = 0
            for y in py0..<py1 { for x in px0..<px1 where lum[y * w + x] > 200 { white += 1 } }
            let padArea: Int = (px1 - px0) * (py1 - py0)
            guard Double(white) > 0.6 * Double(padArea) else { continue }
            boxes.append((x0, y0, x1, y1))
        }
        var found: [Rect] = []
        for (i, a) in boxes.enumerated() {
            let ah = Double(a.y1 - a.y0)
            let acx = Double(a.x0 + a.x1) / 2, acy = Double(a.y0 + a.y1) / 2
            var neighbours = 0
            for (j, b) in boxes.enumerated() where j != i {
                let bh = Double(b.y1 - b.y0)
                guard max(ah, bh) / max(1, min(ah, bh)) <= 1.8 else { continue }
                let reach = 1.6 * max(ah, bh)
                let bcx: Double = Double(b.x0 + b.x1) / 2
                let bcy: Double = Double(b.y0 + b.y1) / 2
                if abs(bcx - acx) < reach && abs(bcy - acy) < reach {
                    neighbours += 1
                    if neighbours >= 2 { break }
                }
            }
            if neighbours >= 2 {
                found.append(Rect(x0: Double(a.x0), y0: Double(a.y0), x1: Double(a.x1), y1: Double(a.y1)))
            }
        }
        return found
    }

    static func textGlyphs(lum: [UInt8], width w: Int, height h: Int) -> Int {
        textGlyphBoxes(lum: lum, width: w, height: h).count
    }

    // MARK: Lettering (AI text recognition)

    /// Lines of lettering on the page, found with the Vision framework's text recogniser
    /// (Korean, Japanese, Chinese, English). Falls back to the glyph heuristic when Vision
    /// finds nothing. Rectangles are in sample pixels, origin top-left.
    static func lettering(lum: [UInt8], width w: Int, height h: Int) -> [Rect] {
        var found: [Rect] = []
        // Vision reads small scanned lettering better at twice the size.
        let k = 2
        if let space = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
           let provider = CGDataProvider(data: Data(lum) as CFData),
           let gray = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                              space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent),
           let ctx = CGContext(data: nil, width: w * k, height: h * k, bitsPerComponent: 8, bytesPerRow: 0,
                               space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
            ctx.interpolationQuality = .high
            ctx.draw(gray, in: CGRect(x: 0, y: 0, width: w * k, height: h * k))
            if let big = ctx.makeImage() {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = false
                request.minimumTextHeight = 0.008
                let wanted = ["ko-KR", "ja-JP", "zh-Hans", "en-US"]
                if let supported = try? request.supportedRecognitionLanguages() {
                    request.recognitionLanguages = wanted.filter { supported.contains($0) }
                }
                let handler = VNImageRequestHandler(cgImage: big, options: [:])
                if (try? handler.perform([request])) != nil {
                    for obs in request.results ?? [] {
                        guard let top = obs.topCandidates(1).first, top.confidence >= 0.3 else { continue }
                        let letters = top.string.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
                        guard letters >= 1 else { continue }
                        let b = obs.boundingBox
                        let W = Double(w), H = Double(h)
                        var r = Rect(x0: Double(b.minX) * W, y0: (1 - Double(b.maxY)) * H,
                                     x1: Double(b.maxX) * W, y1: (1 - Double(b.minY)) * H)
                        // A box can hold several lines: letter size from its area per letter.
                        let chars = top.string.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
                        r.letter = min(min(r.w, r.h), (r.w * r.h / Double(max(1, chars))).squareRoot())
                        found.append(r)
                    }
                }
            }
        }
        // Small or rough scans: Vision can miss whole balloons. Lettering the glyph heuristic
        // finds outside every Vision box is added too (a glyph's longer side ≈ one letter,
        // since a Korean syllable can fall apart into separate strokes).
        for var g in textGlyphBoxes(lum: lum, width: w, height: h) {
            let cx = (g.x0 + g.x1) / 2, cy = (g.y0 + g.y1) / 2
            guard !found.contains(where: { cx >= $0.x0 - 2 && cx <= $0.x1 + 2 && cy >= $0.y0 - 2 && cy <= $0.y1 + 2 }) else { continue }
            g.letter = max(g.w, g.h)
            g.glyph = true
            found.append(g)
        }
        return found
    }

    /// Size of one letter in a line box: its height for horizontal lines, its width for
    /// vertical ones.
    static func letterSize(_ r: Rect) -> Double { r.letter > 0 ? r.letter : min(r.w, r.h) }

    // MARK: Text-aware screens

    /// Letters are shown at least this tall (screen pixels) when the panel allows; the default
    /// suits the Xteink X4 (217 ppi), sharper screens pass their own (`letterTargetPixels`).
    static let letterTarget = 15.0
    /// Panels with lettering may be enlarged up to this (relative to the whole page on screen).
    static let maxTextZoom = 2.2

    /// Screens for one page, panel by panel in reading order. A panel is never cut: big
    /// panels stay one piece. Neighbouring panels share a screen (side by side, or stacked
    /// when that shows them bigger) as long as every panel's lettering still shows at least
    /// `letterTarget` pixels tall; a small panel full of small lettering gets its own screen,
    /// enlarged up to `maxTextZoom`. Panels without lettering only need to show as big as on
    /// the whole page.
    static func textScreens(lum: [UInt8], width w: Int, height h: Int, rtl: Bool,
                            screen: (Double, Double), letters: [Rect], letterTarget: Double = PanelSplitter.letterTarget,
                            gap: Double = 10) -> [Screen] {
        let W = Double(w), H = Double(h)
        let (sw, sh) = screen
        let base = min(sw / W, sh / H)
        let tiers = panels(lum: lum, width: w, height: h, rtl: rtl)
        let count = tiers.reduce(0) { $0 + $1.count }
        let area = tiers.joined().reduce(0) { $0 + $1.w * $1.h }
        if count <= 1 || area < 0.45 * W * H {
            let grid = pieces(lum: lum, width: w, height: h, rtl: rtl, screen: screen)
            return screens(grid, pageWidth: W, screen: screen, gap: gap)
        }
        struct Panel {
            var rect: Rect; var tier: Int; var need = 0.0; var hasText = false
            init(rect r: Rect, tier: Int, letters: [Rect], pageHeight H: Double, target: Double) {
                rect = r
                self.tier = tier
                let inside = letters.filter { b in
                    let cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2
                    return cx >= r.x0 && cx < r.x1 && cy >= r.y0 && cy < r.y1
                }
                // Smallish lettering decides (the lower quartile), so big sound effects don't.
                let sizes = inside.map(PanelSplitter.letterSize).filter { $0 < 0.06 * H }.sorted()
                if !sizes.isEmpty {
                    need = target / sizes[sizes.count / 4]
                    hasText = true
                }
            }
        }
        let padX = W * 0.012, padY = H * 0.012
        var list: [Panel] = []
        for (t, original) in tiers.enumerated() {
            var tier = original
            var i = 0
            while tier.count > 1 && i < tier.count {
                if tier[i].w < 0.2 * W {
                    let j = i > 0 ? i - 1 : i + 1
                    tier[min(i, j)] = tier[i].union(tier[j])
                    tier.remove(at: max(i, j))
                    i = 0
                    continue
                }
                i += 1
            }
            for p in tier {
                let r = Rect(x0: max(0, p.x0 - padX), y0: max(0, p.y0 - padY),
                             x1: min(W, p.x1 + padX), y1: min(H, p.y1 + padY))
                let whole = Panel(rect: r, tier: t, letters: letters, pageHeight: H, target: letterTarget)
                // A long flat strip whose lettering would show too small on its own is read in
                // parts cut between its speech balloons (first-read part first). Big panels stay whole.
                let alone = min(sw / r.w, sh / r.h, maxTextZoom * base)
                if whole.hasText && alone < whole.need * 0.95 && r.w > 1.5 * r.h && r.w * r.h < 0.5 * W * H {
                    var cuts = dialogueCuts(r, letters: letters, lum: lum, width: w, height: h,
                                            need: whole.need, screen: screen, base: base)
                    if rtl { cuts.reverse() }
                    // Parts never share a row, so each is stacked under the previous one.
                    for (k, c) in cuts.enumerated() {
                        list.append(Panel(rect: c, tier: t * 100 + k + 1, letters: letters, pageHeight: H, target: letterTarget))
                    }
                } else {
                    list.append(whole)
                }
            }
        }
        func scale(_ rows: [Rect], text: Bool) -> Double {
            let maxW = rows.map { $0.w }.max() ?? 1
            let sumH = rows.reduce(0) { $0 + $1.h }
            let fit = min(sw / maxW, (sh - gap * Double(rows.count - 1)) / sumH)
            return min(fit, (text ? maxTextZoom : maxZoom) * base)
        }
        func fits(_ rows: [Rect], _ ps: [Panel]) -> Bool {
            let text = ps.contains { $0.hasText }
            let need = max(ps.map { $0.need }.max() ?? 0, base)
            return scale(rows, text: text) >= need
        }
        var groups: [(rows: [Rect], lastTier: Int, panels: [Panel])] = []
        for p in list {
            guard var g = groups.last else { groups.append((rows: [p.rect], lastTier: p.tier, panels: [p])); continue }
            let ps = g.panels + [p]
            var placed = false
            if g.lastTier == p.tier, let last = g.rows.last {
                // Side by side, as on the page.
                var rows = g.rows
                rows[rows.count - 1] = last.union(p.rect)
                if fits(rows, ps) { g.rows = rows; placed = true }
            }
            if !placed {
                // Below the others.
                let rows = g.rows + [p.rect]
                if fits(rows, ps) { g.rows = rows; g.lastTier = p.tier; placed = true }
            }
            if placed {
                g.panels = ps
                groups[groups.count - 1] = g
            } else {
                groups.append((rows: [p.rect], lastTier: p.tier, panels: [p]))
            }
        }
        let result: [Screen] = groups.map { g in
            let s = scale(g.rows, text: g.panels.contains { $0.hasText })
            let height = g.rows.reduce(0) { $0 + $1.h * s } + gap * Double(g.rows.count - 1)
            return Screen(pieces: g.rows.map { (rect: $0, scale: s) }, height: height)
        }
        debugLog(width: w, height: h, letters: letters, panels: list.map { ($0.rect, $0.need) }, screens: result)
        return result
    }

    private static let logLock = NSLock()

    /// With COMICPRESS_PANEL_LOG=<file>, one JSON line per page: lettering, panels and screens
    /// (sample pixels), for tuning the layout.
    private static func debugLog(width: Int, height: Int, letters: [Rect], panels: [(Rect, Double)], screens: [Screen]) {
        guard let path = ProcessInfo.processInfo.environment["COMICPRESS_PANEL_LOG"] else { return }
        func box(_ r: Rect) -> [Double] { [r.x0, r.y0, r.x1, r.y1].map { ($0 * 10).rounded() / 10 } }
        let entry: [String: Any] = [
            "w": width, "h": height,
            "letters": letters.map { box($0) + [($0.letter * 10).rounded() / 10] },
            "panels": panels.map { ["r": box($0.0), "need": ($0.1 * 1000).rounded() / 1000] as [String: Any] },
            "screens": screens.map { s in ["scale": ((s.pieces.first?.scale ?? 0) * 1000).rounded() / 1000,
                                           "rows": s.pieces.map { box($0.rect) }] as [String: Any] },
        ]
        guard var data = try? JSONSerialization.data(withJSONObject: entry) else { return }
        data.append(0x0A)
        logLock.lock(); defer { logLock.unlock() }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        if let fh = FileHandle(forWritingAtPath: path) {
            fh.seekToEndOfFile()
            fh.write(data)
            fh.closeFile()
        }
    }

    /// Splits a long flat strip into left-to-right parts between its speech balloons, so each
    /// part shows its lettering big enough. Balloons are columns of lettering; the cut goes
    /// through the emptiest column between two balloons. Neighbouring parts are joined again
    /// while they still show big enough. Without separate balloons, equal overlapping parts.
    static func dialogueCuts(_ r: Rect, letters: [Rect], lum: [UInt8], width w: Int, height h: Int,
                             need: Double, screen: (Double, Double), base: Double) -> [Rect] {
        let (sw, sh) = screen
        func shows(_ a: Double, _ b: Double) -> Bool {
            min(sw / (b - a), sh / r.h, maxTextZoom * base) >= need * 0.95
        }
        // Balloons: x-ranges of lettering inside the strip, merged when they overlap or nearly touch.
        let inside = letters.filter { b in
            let cx = (b.x0 + b.x1) / 2, cy = (b.y0 + b.y1) / 2
            return cx >= r.x0 && cx < r.x1 && cy >= r.y0 && cy < r.y1
        }.sorted { $0.x0 < $1.x0 }
        var balloons: [(Double, Double)] = []
        for b in inside {
            let slack = letterSize(b) * 1.2
            if let last = balloons.last, b.x0 <= last.1 + slack {
                balloons[balloons.count - 1].1 = max(last.1, b.x1)
            } else {
                balloons.append((b.x0, b.x1))
            }
        }
        var bounds: [Double] = [r.x0]
        if balloons.count >= 2 {
            for i in 0..<(balloons.count - 1) {
                let a = Int(balloons[i].1.rounded(.up)), b = Int(balloons[i + 1].0.rounded(.down))
                guard b > a else { bounds.append((balloons[i].1 + balloons[i + 1].0) / 2); continue }
                // Emptiest column between the two balloons.
                var best = a, bestInk = Int.max
                let y0 = max(0, Int(r.y0)), y1 = min(h, Int(r.y1))
                for x in a..<min(b, w) {
                    var ink = 0
                    for y in y0..<y1 where lum[y * w + x] < 160 { ink += 1 }
                    if ink < bestInk { bestInk = ink; best = x }
                }
                bounds.append(Double(best))
            }
        }
        bounds.append(r.x1)
        // Join neighbouring segments while the joined part still shows big enough.
        var segments: [(Double, Double)] = []
        for i in 0..<(bounds.count - 1) {
            let seg = (bounds[i], bounds[i + 1])
            if let last = segments.last, shows(last.0, seg.1) {
                segments[segments.count - 1].1 = seg.1
            } else {
                segments.append(seg)
            }
        }
        // Slivers (under a quarter of the strip) join their narrower neighbour.
        var k = 0
        while segments.count > 1 && k < segments.count {
            if segments[k].1 - segments[k].0 < 0.25 * r.w {
                let j: Int
                if k == 0 { j = 1 } else if k == segments.count - 1 { j = k - 1 } else {
                    let left = segments[k - 1].1 - segments[k - 1].0, right = segments[k + 1].1 - segments[k + 1].0
                    j = left <= right ? k - 1 : k + 1
                }
                let lo = min(k, j), hi = max(k, j)
                segments[lo] = (segments[lo].0, segments[hi].1)
                segments.remove(at: hi)
                k = 0
                continue
            }
            k += 1
        }
        // A segment that is still too wide (one long balloon row) is halved.
        var parts: [(Double, Double)] = []
        for seg in segments {
            if !shows(seg.0, seg.1) && segments.count == 1 {
                let alone = min(sw / (seg.1 - seg.0), sh / r.h, maxTextZoom * base)
                let n = min(3, Int((need / alone).rounded(.up)))
                let width = seg.1 - seg.0
                let overlap = width * 0.08
                let pw = (width + overlap * Double(n - 1)) / Double(n)
                for k in 0..<n {
                    let x0 = seg.0 + Double(k) * (pw - overlap)
                    parts.append((x0, min(seg.1, x0 + pw)))
                }
            } else {
                parts.append(seg)
            }
        }
        // A little overlap so nothing at a cut is lost.
        let pad = r.w * 0.02
        return parts.map { Rect(x0: max(r.x0, $0.0 - pad), y0: r.y0, x1: min(r.x1, $0.1 + pad), y1: r.y1) }
    }

    /// Groups consecutive pieces into screens: each piece fitted to the screen (capped at
    /// `maxZoom`), stacked top to bottom while they fit.
    static func screens(_ pieces: [Rect], pageWidth W: Double, screen: (Double, Double),
                        gap: Double = 10) -> [Screen] {
        let (sw, sh) = screen
        let cap = maxZoom * sw / W
        var out: [Screen] = []
        for p in pieces {
            let s = min(sw / p.w, sh / p.h, cap)
            let h = p.h * s
            if var g = out.last, g.height + gap + h <= sh {
                g.pieces.append((p, s))
                g.height += gap + h
                out[out.count - 1] = g
            } else {
                out.append(Screen(pieces: [(p, s)], height: h))
            }
        }
        return out
    }
}
