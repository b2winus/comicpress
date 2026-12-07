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

    /// How big panels are shown, relative to the whole page fitted to the screen. About 2–3
    /// screens per page: panels are joined while they still show 1.3× bigger, only panels that
    /// would show smaller than the whole page are halved, and nothing is enlarged past 1.7×.
    static let targetZoom = 1.3
    static let maxZoom = 1.7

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
