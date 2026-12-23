import Foundation

/// Finds what a scan adds around a comic page (scanner borders, page numbers, stamps, dust) so the
/// auto crop can go past it. Works on a small luminance copy (row 0 = top) and never touches pixels
/// of the page itself: it only decides how far the crop may go. Anything doubtful is kept.
enum ScanCleanup {
    enum Side: Int, CaseIterable { case left, top, right, bottom }

    /// Distances from the left, top, right and bottom edge, in sample pixels.
    struct Insets: Equatable {
        var left = 0, top = 0, right = 0, bottom = 0
        subscript(_ s: Side) -> Int {
            get { switch s { case .left: return left; case .top: return top; case .right: return right; case .bottom: return bottom } }
            set { switch s { case .left: left = newValue; case .top: top = newValue; case .right: right = newValue; case .bottom: bottom = newValue } }
        }
    }

    /// A small mark in the margin. Position as fractions of the page, so pages compare.
    struct Spot: Equatable {
        var side: Side
        var along: Double     // centre along the side
        var distance: Double  // centre to the page edge
        var numberLike: Bool

        /// Same place on another page; left and right pages mirror each other.
        func matches(_ o: Spot) -> Bool {
            guard abs(distance - o.distance) <= 0.015 else { return false }
            if side == o.side { return abs(along - o.along) <= 0.03 || (side == .top || side == .bottom) && abs(1 - along - o.along) <= 0.03 }
            return side.rawValue % 2 == 0 && o.side.rawValue % 2 == 0 && abs(along - o.along) <= 0.03
        }
    }

    struct Result {
        /// Blank border around the page content.
        var insets: Insets
        /// The part of `insets` that holds scan leftovers and must go (0 = that side is clean).
        var dirty: Insets
        /// Small marks in the margins, removed or not (used to find the ones that repeat).
        var spots: [Spot]
    }

    /// Marks found at the same place on several pages: page numbers, running titles, scanner stamps.
    static func repeated(_ pages: [[Spot]]) -> [Spot] {
        var out: [Spot] = []
        for (i, spots) in pages.enumerated() {
            for s in spots where !out.contains(where: { $0 == s }) {
                var others = 0, numbers = s.numberLike
                for (j, p) in pages.enumerated() where j != i {
                    if let m = p.first(where: { $0.matches(s) }) { others += 1; numbers = numbers && m.numberLike }
                }
                if others >= 2 || (others == 1 && numbers) { out.append(s) }
            }
        }
        return out
    }

    /// - Parameters:
    ///   - tilt: degrees the page was turned by the deskew step; the corners it left white are skipped.
    ///   - known: marks that repeat through the volume.
    /// - Returns: nil when there is nothing to trim.
    static func analyze(lum source: [UInt8], width w: Int, height h: Int, tilt: Double = 0, known: [Spot] = []) -> Result? {
        var lum = source
        var dirty = Insets()
        var spots: [Spot] = []
        var hist = [Int](repeating: 0, count: 256)
        for v in source { hist[Int(v)] += 1 }
        var acc = 0, paper = 255
        for i in 0..<256 { acc += hist[i]; if acc >= w * h * 95 / 100 { paper = i; break } }

        // Without paper (dark pages) or on long webtoon strips, only plain blank edges are trimmed.
        if paper >= 150, w >= 100, h >= 100, h <= w * 2 {
            let clean = UInt8(paper)
            for side in Side.allCases {
                dirty[side] = eraseBorder(&lum, w, h, side: side, paper: paper, tilt: tilt)
            }
            var marks = findMarks(lum, w, h, paper: paper, frame: dirty, known: known, spots: &spots)
            // A mark must end up completely outside the crop, or it stays.
            while true {
                var cleaned = lum
                for m in marks { for i in m.pixels { cleaned[i] = clean } }
                let box = trim(cleaned, w, h)
                let cut = marks.filter { m in
                    guard let b = box else { return true }
                    return m.x1 > b.left && m.x0 < w - b.right && m.y1 > b.top && m.y0 < h - b.bottom
                }
                if cut.isEmpty {
                    guard let box else { return nil }
                    for m in marks { dirty[m.side] = max(dirty[m.side], m.reach) }
                    for s in Side.allCases { dirty[s] = min(dirty[s], box[s]) }
                    return Result(insets: box, dirty: dirty, spots: spots)
                }
                marks.removeAll { m in cut.contains { $0.x0 == m.x0 && $0.y0 == m.y0 } }
            }
        }
        guard let box = trim(lum, w, h) else { return nil }
        return Result(insets: box, dirty: Insets(), spots: [])
    }

    // MARK: Blank edges

    /// Trims uniform lines from every side. A uniformly dark line is a scanner border only while it
    /// touches the page edge: once white paper has been trimmed on that side, a dark line is
    /// artwork (a panel frame, a solid black area) and trimming stops there.
    static func trim(_ lum: [UInt8], _ w: Int, _ h: Int) -> Insets? {
        func isEmpty(count: Int, sawPaper: inout Bool, at: (Int) -> UInt8) -> Bool {
            guard count > 0 else { return true }
            var sum = 0
            for i in 0..<count { sum += Int(at(i)) }
            let mean = sum / count
            var outliers = 0
            for i in 0..<count where abs(Int(at(i)) - mean) > 50 { outliers += 1 }
            guard outliers <= max(1, count / 150) else { return false }
            if mean >= 128 { sawPaper = true; return true }
            return !sawPaper
        }
        var x0 = 0, x1 = w, y0 = 0, y1 = h
        var paperT = false, paperB = false, paperL = false, paperR = false
        let maxX = Int(Double(w) * 0.3), maxY = Int(Double(h) * 0.3)
        for _ in 0..<2 {
            while y0 < maxY && isEmpty(count: x1 - x0, sawPaper: &paperT, at: { lum[y0 * w + x0 + $0] }) { y0 += 1 }
            while (h - y1) < maxY && isEmpty(count: x1 - x0, sawPaper: &paperB, at: { lum[(y1 - 1) * w + x0 + $0] }) { y1 -= 1 }
            while x0 < maxX && isEmpty(count: y1 - y0, sawPaper: &paperL, at: { lum[(y0 + $0) * w + x0] }) { x0 += 1 }
            while (w - x1) < maxX && isEmpty(count: y1 - y0, sawPaper: &paperR, at: { lum[(y0 + $0) * w + x1 - 1] }) { x1 -= 1 }
        }
        let trimmed = x0 > 1 || y0 > 1 || (w - x1) > 1 || (h - y1) > 1
        guard trimmed, x1 - x0 > w * 2 / 5, y1 - y0 > h * 2 / 5 else { return nil }
        return Insets(left: x0, top: y0, right: w - x1, bottom: h - y1)
    }

    // MARK: Scanner borders

    /// Whitens a dark scanner border on one side, also a slanted one or one that covers only part of
    /// the side. Its inner boundary must be (nearly) one straight line along the page; dark artwork
    /// that runs off the page has an irregular outline or ends abruptly, and is left alone.
    /// Returns how deep the border reaches.
    private static func eraseBorder(_ lum: inout [UInt8], _ w: Int, _ h: Int, side: Side, paper: Int, tilt: Double) -> Int {
        let vertical = side == .left || side == .right
        let n = vertical ? h : w, depth = vertical ? w : h
        func index(_ d: Int, _ p: Int) -> Int {
            switch side {
            case .left: return p * w + d
            case .right: return p * w + (w - 1 - d)
            case .top: return d * w + p
            case .bottom: return (h - 1 - d) * w + p
            }
        }
        let a = tilt * .pi / 180, ca = cos(a), sa = sin(a)
        /// Corner left white by the deskew rotation (sample coordinates, y down).
        func outside(_ i: Int) -> Bool {
            guard tilt != 0 else { return false }
            let dx = Double(i % w) + 0.5 - Double(w) / 2, dy = Double(i / w) + 0.5 - Double(h) / 2
            let x = dx * ca + dy * sa, y = dy * ca - dx * sa
            return abs(x) > Double(w) / 2 - 1.5 || abs(y) > Double(h) / 2 - 1.5
        }
        let dark = paper * 42 / 100, light = paper - 45
        let limit = depth * 15 / 100, gapLimit = depth * 5 / 100, tol = max(3, n * 6 / 1000)

        /// Start and end of the dark run at the edge for every position (end 0 = none).
        func runs(gap: Bool) -> (start: [Int], end: [Int]) {
            var start = [Int](repeating: 0, count: n), end = start
            for p in 0..<n {
                var d = 0
                while d < limit && outside(index(d, p)) { d += 1 }
                let lead = d + (gap ? gapLimit : 3)
                while d < lead && Int(lum[index(d, p)]) >= dark { d += 1 }
                guard Int(lum[index(d, p)]) < dark else { continue }
                start[p] = d
                var last = d
                while d < depth / 2 && d - last <= 2 {
                    if Int(lum[index(d, p)]) < dark { last = d }
                    d += 1
                }
                end[p] = last + 1
            }
            return (start, end)
        }

        for gap in [false, true] {
            let (start, end) = runs(gap: gap)
            let hit = (0..<n).filter { end[$0] > 0 }
            guard hit.count >= n * (gap ? 97 : 30) / 100 else { continue }
            // Straight line through the medians of 10 sections (robust to artwork touching the border).
            var pts: [(Double, Double)] = []
            for k in 0..<10 {
                let part = hit[(hit.count * k / 10)..<(hit.count * (k + 1) / 10)]
                guard !part.isEmpty else { continue }
                let e = part.map { end[$0] }.sorted()
                pts.append((Double(part[part.startIndex + part.count / 2]), Double(e[e.count / 2])))
            }
            var slopes: [Double] = []
            for i in 0..<pts.count { for j in (i + 1)..<max(i + 1, pts.count) where pts[j].0 > pts[i].0 {
                slopes.append((pts[j].1 - pts[i].1) / (pts[j].0 - pts[i].0))
            } }
            guard !slopes.isEmpty else { continue }
            let slope = slopes.sorted()[slopes.count / 2]
            let base = pts.map { $0.1 - slope * $0.0 }.sorted()[pts.count / 2]
            guard abs(slope) <= 0.06 else { continue }
            let line = (0..<n).map { max(0, Int((base + slope * Double($0)).rounded())) }
            let deepest = max(line[0], line[n - 1])
            guard deepest >= 4, deepest <= limit else { continue }
            var fits = 0, short = 0, paperAfter = 0
            var thickness: [Int] = []
            for p in 0..<n {
                if abs(end[p] - line[p]) <= tol { fits += 1 } else if end[p] < line[p] { short += 1 }
                if end[p] > 0 {
                    thickness.append(end[p] - start[p])
                    if Int(lum[index(min(depth - 1, end[p] + 5), p)]) >= light { paperAfter += 1 }
                }
            }
            guard fits >= n * 60 / 100, short <= n * 8 / 100 else { continue }
            if gap {
                // Behind white: a thick band over the full side with paper after it, or it may be a panel frame.
                thickness.sort()
                guard thickness[thickness.count / 2] >= max(5, depth / 100), paperAfter >= n * 80 / 100 else { continue }
            }
            var reach = 0
            for p in 0..<n where end[p] > 0 {
                var stop = min(end[p], line[p] + tol)
                if stop == end[p] {
                    // the blurred edge of the border, up to the paper
                    var k = 0
                    while k < 6, stop + 1 < depth, Int(lum[index(stop, p)]) < light,
                          Int(lum[index(stop + 1, p)]) >= Int(lum[index(stop, p)]) { stop += 1; k += 1 }
                    stop = min(depth, stop + 1)
                } else {
                    stop = line[p]
                }
                for d in 0..<stop { lum[index(d, p)] = UInt8(paper) }
                reach = max(reach, stop)
            }
            return reach
        }
        return 0
    }

    // MARK: Small marks

    private struct Mark {
        var side: Side
        var x0: Int, y0: Int, x1: Int, y1: Int
        var reach: Int      // from the page edge to the inner end of the mark
        var pixels: [Int]
    }

    /// Small marks standing alone in the margin, outside all artwork.
    private static func findMarks(_ lum: [UInt8], _ w: Int, _ h: Int, paper: Int, frame: Insets,
                                  known: [Spot], spots: inout [Spot]) -> [Mark] {
        let r = max(3, max(w, h) / 250)
        let limit = paper - 45
        // Ink grown by r in both directions, so the letters of a word become one cluster.
        var grown = [Bool](repeating: false, count: w * h)
        var rowPass = grown
        for y in 0..<h {
            var last = -10_000
            for x in 0..<w { if Int(lum[y * w + x]) < limit { last = x }; if x - last <= r { rowPass[y * w + x] = true } }
            last = 10_000_000
            for x in stride(from: w - 1, through: 0, by: -1) { if Int(lum[y * w + x]) < limit { last = x }; if last - x <= r { rowPass[y * w + x] = true } }
        }
        for x in 0..<w {
            var last = -10_000
            for y in 0..<h { if rowPass[y * w + x] { last = y }; if y - last <= r { grown[y * w + x] = true } }
            last = 10_000_000
            for y in stride(from: h - 1, through: 0, by: -1) { if rowPass[y * w + x] { last = y }; if last - y <= r { grown[y * w + x] = true } }
        }

        struct Cluster { var x0: Int, y0: Int, x1: Int, y1: Int, pixels: [Int] }
        var clusters: [Cluster] = []
        var stack: [Int] = []
        let keepPixels = w * h / 40   // a mark is never this large; do not store big drawings
        for s in 0..<(w * h) where grown[s] {
            var c = Cluster(x0: w, y0: h, x1: 0, y1: 0, pixels: [])
            grown[s] = false
            stack.append(s)
            while let i = stack.popLast() {
                let x = i % w, y = i / w
                if Int(lum[i]) < limit { c.x0 = min(c.x0, x); c.x1 = max(c.x1, x + 1); c.y0 = min(c.y0, y); c.y1 = max(c.y1, y + 1) }
                if c.pixels.count < keepPixels { c.pixels.append(i) }
                if x > 0, grown[i - 1] { grown[i - 1] = false; stack.append(i - 1) }
                if x < w - 1, grown[i + 1] { grown[i + 1] = false; stack.append(i + 1) }
                if y > 0, grown[i - w] { grown[i - w] = false; stack.append(i - w) }
                if y < h - 1, grown[i + w] { grown[i + w] = false; stack.append(i + w) }
            }
            clusters.append(c)
        }

        // Letters set apart but in line (a vertical note, "- 24 -") are judged as one mark, not one by one.
        let reachGap = max(w, h) * 25 / 1000, speck = max(w, h) * 4 / 1000
        func mergeable(_ c: Cluster) -> Bool { max(c.x1 - c.x0, c.y1 - c.y0) >= speck && max(c.x1 - c.x0, c.y1 - c.y0) <= max(w, h) / 3 && min(c.x1 - c.x0, c.y1 - c.y0) <= max(w, h) * 35 / 1000 }
        var merged = true
        while merged {
            merged = false
            var i = 0
            while i < clusters.count {
                if mergeable(clusters[i]) {
                    var j = i + 1
                    while j < clusters.count {
                        let a = clusters[i], b = clusters[j]
                        let gx = max(a.x0, b.x0) - min(a.x1, b.x1), gy = max(a.y0, b.y0) - min(a.y1, b.y1)
                        if mergeable(b) && ((gx < 0 && gy <= reachGap) || (gy < 0 && gx <= reachGap)) {
                            clusters[i] = Cluster(x0: min(a.x0, b.x0), y0: min(a.y0, b.y0), x1: max(a.x1, b.x1), y1: max(a.y1, b.y1), pixels: a.pixels + b.pixels)
                            clusters.remove(at: j)
                            merged = true
                            if !mergeable(clusters[i]) { break }
                        } else { j += 1 }
                    }
                }
                i += 1
            }
        }

        // Page area inside the scanner borders; distances are measured from there.
        let fx0 = frame.left, fy0 = frame.top, fx1 = w - frame.right, fy1 = h - frame.bottom
        let fw = Double(max(1, fx1 - fx0)), fh = Double(max(1, fy1 - fy0))
        let pageW = w * 10 > h * 11 ? fw / 2 : fw   // one page of a spread

        func fractions(_ c: Cluster) -> [(side: Side, outer: Double, inner: Double)] {
            [(.left, Double(c.x0 - fx0) / fw, Double(c.x1 - fx0) / fw), (.right, Double(fx1 - c.x1) / fw, Double(fx1 - c.x0) / fw),
             (.top, Double(c.y0 - fy0) / fh, Double(c.y1 - fy0) / fh), (.bottom, Double(fy1 - c.y1) / fh, Double(fy1 - c.y0) / fh)]
        }
        var marks: [Mark] = []
        var small: [(Cluster, dust: Bool, number: Bool)] = []
        var art = (x0: w, y0: h, x1: 0, y1: 0)
        func add(_ c: Cluster, _ side: Side) {
            let reach: Int
            switch side {
            case .left: reach = c.x1 + 1
            case .right: reach = w - c.x0 + 1
            case .top: reach = c.y1 + 1
            case .bottom: reach = h - c.y0 + 1
            }
            marks.append(Mark(side: side, x0: c.x0, y0: c.y0, x1: c.x1, y1: c.y1, reach: reach, pixels: c.pixels))
        }
        var slivers: [(Cluster, Side)] = []
        for c in clusters {
            let bw = Double(c.x1 - c.x0), bh = Double(c.y1 - c.y0)
            // Dirt, a hairline or a sliver of the next page right at the edge.
            if let e = fractions(c).filter({ $0.inner <= 0.025 }).min(by: { $0.inner < $1.inner }) {
                slivers.append((c, e.side))
            } else if (bh <= 0.035 * fh && bw <= 0.35 * pageW) || (bw <= 0.035 * fh && bh <= 0.12 * fh) {
                small.append((c, dust: max(bw, bh) <= 0.007 * fh, number: bw <= 0.09 * pageW && bh <= 0.027 * fh))
            } else {
                art = (min(art.x0, c.x0), min(art.y0, c.y0), max(art.x1, c.x1), max(art.y1, c.y1))
            }
        }
        guard art.x1 > art.x0 else { return [] }   // text only or empty: nothing to compare with
        for (c, side) in slivers { add(c, side) }

        for (c, dust, number) in small {
            var sides: [Side] = []
            if c.x1 <= art.x0 { sides.append(.left) }
            if c.x0 >= art.x1 { sides.append(.right) }
            if c.y1 <= art.y0 { sides.append(.top) }
            if c.y0 >= art.y1 { sides.append(.bottom) }
            // Outside the artwork, nearest margin first.
            let f = fractions(c).filter { sides.contains($0.side) }.sorted { $0.outer + $0.inner < $1.outer + $1.inner }
            guard let e = f.first, (e.outer + e.inner) / 2 <= 0.12 else { continue }
            if dust { add(c, e.side); continue }
            let along = e.side == .left || e.side == .right
                ? (Double(c.y0 + c.y1) / 2 - Double(fy0)) / fh : (Double(c.x0 + c.x1) / 2 - Double(fx0)) / fw
            let spot = Spot(side: e.side, along: along, distance: (e.outer + e.inner) / 2, numberLike: number)
            spots.append(spot)
            // Lettering that does not repeat may belong to the story, so on its own only something
            // the size of a page number, very close to the edge and not at the top, is removed.
            if known.contains(where: { $0.matches(spot) }) || (number && e.inner <= 0.06 && e.side != .top) { add(c, e.side) }
        }
        return marks
    }
}

/// Estimates the shadow a scanner or the curve of a book leaves on a page.
///
/// Paper brightness is followed along lines parallel to each page edge. A shadow darkens (nearly)
/// the whole length of such a line, also between panels and inside balloons; a grey panel or
/// screentone only part of it, so drawings keep their tone. The lines may be slanted, because books
/// rarely lie straight on the glass, and each page of a spread is measured on its own, so the dark
/// band along the spine in the middle is found too.
enum ScanShading {
    /// Relative paper brightness (0.3…1) on a size×size grid, row 0 = top. nil = evenly lit.
    static func map(lum: [UInt8], width w: Int, height h: Int, size g: Int) -> [Float]? {
        guard w >= 64, h >= 64 else { return nil }
        var grid = [Float](repeating: 1, count: g * g)
        let parts = w * 10 > h * 11 ? [(0, w / 2), (w / 2, w)] : [(0, w)]
        for (x0, x1) in parts {
            let pw = x1 - x0
            var v = [Float](repeating: 0, count: pw * h)
            for y in 0..<h { for x in 0..<pw { v[y * pw + x] = Float(lum[y * w + x0 + x]) / 255 } }
            let cols = Axis(v, pw, h)
            var t = [Float](repeating: 0, count: pw * h)   // transposed, column shading removed
            for y in 0..<h { for x in 0..<pw {
                t[x * h + y] = min(1, v[y * pw + x] / Float(cols?.value(Double(x) + 0.5, Double(y) + 0.5) ?? 1))
            } }
            let rows = Axis(t, h, pw)
            guard cols != nil || rows != nil else { continue }
            for gy in 0..<g { for gx in 0..<g {
                let x = (Double(gx) + 0.5) / Double(g) * Double(w) - Double(x0), y = (Double(gy) + 0.5) / Double(g) * Double(h)
                guard x >= 0, x < Double(pw) else { continue }
                grid[gy * g + gx] = Float(max(0.3, (cols?.value(x, y) ?? 1) * (rows?.value(y, x) ?? 1)))
            } }
        }
        guard (grid.min() ?? 1) < 0.97 else { return nil }
        return grid
    }

    /// Shading that depends on the distance to the left and right edge of `v`.
    private struct Axis {
        private static let bin = 4
        private let h: Int
        private let left: [Double], right: [Double]
        private let leftShear: Double, rightShear: Double

        init?(_ v: [Float], _ w: Int, _ h: Int) {
            self.h = h
            let bin = Self.bin, cell = 12
            let nx = w / bin, ny = h / cell
            guard nx >= 12, ny >= 5 else { return nil }
            // Paper level of each small cell: its brightest pixels (screentone counts as paper).
            var z = [Double](repeating: 0, count: nx * ny)
            var buf = [Float](repeating: 0, count: bin * cell)
            for j in 0..<ny { for i in 0..<nx {
                var k = 0
                for y in (j * cell)..<((j + 1) * cell) { for x in (i * bin)..<((i + 1) * bin) { buf[k] = v[y * w + x]; k += 1 } }
                buf.sort()
                z[j * nx + i] = Double(buf[k * 9 / 10])
            } }
            let sorted = z.sorted()
            let paper = sorted[min(sorted.count - 1, sorted.count * 85 / 100)]
            guard paper > 0.3 else { return nil }

            /// Brightness profile along lines slanted by `shear` (bins of sideways shift per row of cells).
            func profile(_ shear: Double) -> (left: [Double], right: [Double]) {
                var p = [Double](repeating: -1, count: nx), steady = [Bool](repeating: false, count: nx)
                for i in 0..<nx {
                    var line: [Double] = []
                    for j in 0..<ny {
                        let x = i + Int((shear * (Double(j) + 0.5 - Double(ny) / 2)).rounded())
                        if x >= 0 && x < nx { line.append(z[j * nx + x] / paper) }
                    }
                    guard line.count >= ny * 6 / 10 else { continue }
                    line.sort()
                    let q = line[min(line.count - 1, line.count * 85 / 100)]
                    p[i] = q
                    steady[i] = line.filter { abs($0 - q) <= 0.12 * q }.count * 4 >= line.count
                }
                // Lines that are nearly black are a scanner border, not a shadow: use the value beside them.
                func fill(_ order: [Int]) {
                    guard let first = order.first(where: { p[$0] >= 0.22 }) else { return }
                    for i in order { if i == first { break }; p[i] = p[first]; steady[i] = steady[first] }
                }
                fill(Array(0..<nx)); fill(Array((0..<nx).reversed()))
                // A strong shadow needs paper of an even level along the line; otherwise at most 2×.
                for i in 0..<nx { p[i] = max(steady[i] ? 0.3 : 0.5, p[i]) }
                let top = p.max() ?? 1
                func side(_ q: [Double]) -> [Double] {   // q runs from the edge inwards
                    var e = q.map { min(1, $0 / top) }
                    // Shadows only get darker towards the edge: dips further in are drawings.
                    for i in 1..<nx { e[i] = max(e[i], e[i - 1]) }
                    for i in stride(from: nx - 2, through: 0, by: -1) { e[i] = max(e[i], e[i + 1] - 0.1) }
                    return e.indices.map { (e[max(0, $0 - 1)] + 2 * e[$0] + e[min(nx - 1, $0 + 1)]) / 4 }
                }
                return (side(p), side(Array(p.reversed())))
            }
            func amount(_ e: [Double]) -> Double { e.reduce(0) { $0 + 1 - $1 } }
            let straight = profile(0)
            var l = straight.left, r = straight.right, ls = 0.0, rs = 0.0
            var la = amount(l) * 1.15 + 0.3, ra = amount(r) * 1.15 + 0.3   // a slant must explain clearly more
            for k in 1...8 { for s in [-0.08 * Double(k), 0.08 * Double(k)] {
                let p = profile(s)
                if amount(p.left) > la { l = p.left; ls = s; la = amount(l) }
                if amount(p.right) > ra { r = p.right; rs = s; ra = amount(r) }
            } }
            guard min(l.min() ?? 1, r.min() ?? 1) < 0.98 else { return nil }
            left = l; right = r
            leftShear = ls / Double(cell); rightShear = rs / Double(cell)   // bins per pixel
        }

        func value(_ x: Double, _ y: Double) -> Double {
            func at(_ p: [Double], _ t: Double) -> Double {
                let f = min(Double(p.count - 1), max(0, t - 0.5)), i = Int(f), r = f - Double(i)
                return i + 1 < p.count ? p[i] * (1 - r) + p[i + 1] * r : p[i]
            }
            let b = x / Double(Self.bin), dy = y - Double(h) / 2
            return at(left, b - leftShear * dy) * at(right, Double(right.count) - (b - rightShear * dy))
        }
    }
}
