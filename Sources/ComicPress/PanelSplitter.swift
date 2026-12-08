import Foundation
import CoreGraphics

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

    /// Panels per tier, in reading order.
    static func panels(lum: [UInt8], width w: Int, height h: Int, rtl: Bool) -> [[Rect]] {
        guard w > 8, h > 8 else { return [] }
        let ink = lum.map { $0 < 160 }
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
                tier.append(Rect(x0: Double(x0), y0: Double(ty0), x1: Double(x1), y1: Double(ty1)))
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
    /// or a splash illustration. Those stay whole on small screens instead of being cut up.
    /// A big picture is one panel filling most of the page with no straight frame lines
    /// inside; dialogue is found as clusters of small dark glyphs on white (speech balloons,
    /// caption boxes). Loud sound effects are big and don't count as dialogue.
    static func isSingleImage(lum: [UInt8], width w: Int, height h: Int) -> Bool {
        guard w > 16, h > 16 else { return false }
        let tiers = panels(lum: lum, width: w, height: h, rtl: false)
        let all = Array(tiers.joined())
        let biggest = all.map { $0.w * $0.h }.max() ?? 0
        guard all.count <= 1 || biggest >= 0.7 * Double(w * h) else { return false }
        if all.count == 0 { return true }   // blank or nearly blank page
        let frames = frameLines(lum: lum, width: w, height: h, transposed: false)
                   + frameLines(lum: lum, width: w, height: h, transposed: true)
        guard frames <= 2 else { return false }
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
    static func textGlyphs(lum: [UInt8], width w: Int, height h: Int) -> Int {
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
        var count = 0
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
            if neighbours >= 2 { count += 1 }
        }
        return count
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
