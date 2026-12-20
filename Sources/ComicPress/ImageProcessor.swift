import Foundation
import CoreImage
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// A small 8-bit RGBA copy of an image, used for analysis (never for output).
/// Row 0 is the TOP of the image.
struct PixelSample {
    let width: Int
    let height: Int
    let rgba: [UInt8]

    init?(cgImage: CGImage, maxSide: Int) {
        let longSide = max(cgImage.width, cgImage.height)
        guard longSide > 0 else { return nil }
        let scale = min(1.0, Double(maxSide) / Double(longSide))
        let w = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let h = max(1, Int((Double(cgImage.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: w, height: h)
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(rect)
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: rect)
        guard let base = ctx.data else { return nil }
        let bpr = ctx.bytesPerRow
        let src = base.bindMemory(to: UInt8.self, capacity: bpr * h)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        out.withUnsafeMutableBufferPointer { dst in
            for y in 0..<h {
                memcpy(dst.baseAddress! + y * w * 4, src + y * bpr, w * 4)
            }
        }
        width = w
        height = h
        rgba = out
    }

    /// Luminance 0...255 for every pixel.
    func luminance(gains: (Double, Double, Double) = (1, 1, 1)) -> [UInt8] {
        let n = width * height
        var lum = [UInt8](repeating: 0, count: n)
        rgba.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let r = Double(p[i * 4]) * gains.0
                let g = Double(p[i * 4 + 1]) * gains.1
                let b = Double(p[i * 4 + 2]) * gains.2
                lum[i] = UInt8(min(255, 0.299 * r + 0.587 * g + 0.114 * b))
            }
        }
        return lum
    }
}

/// Volume-wide tone reference: the median paper colour and levels of sample pages.
struct ToneProfile {
    var gains: (Double, Double, Double)
    var black: Double
    var white: Double
    /// Typical blank margin of the volume's portrait pages, as fractions of the page
    /// (left, bottom, right, top in Core Image coordinates). Used to crop every page alike.
    var cropInsets: (Double, Double, Double, Double)? = nil

    /// Typical pages move a little toward the volume median, so the whole book looks even.
    /// A page whose ink level is far off was scanned differently (darker/greyer paper, faded ink):
    /// applying the volume's levels to it would leave it grey, so it keeps its own levels, which
    /// map its own paper to white and ink to black like every other page. A page whose ink is normal
    /// but has no bright paper (dark artwork) takes the volume white point so it is not over-brightened.
    func harmonize(_ c: inout ImageProcessor.ColorAnalysis) -> Bool {
        let blackOff = abs(c.black - black) > 0.12
        let whiteOff = abs(c.white - white) > 0.15
        let gainOutlier = abs(c.gains.0 - gains.0) > 0.15 || abs(c.gains.1 - gains.1) > 0.15 || abs(c.gains.2 - gains.2) > 0.15
        let before = c
        if blackOff {
            // keep the page's own levels
        } else if whiteOff {
            c.white = white
            c.black = c.black * 0.7 + black * 0.3
        } else {
            c.black = c.black * 0.7 + black * 0.3
            c.white = c.white * 0.7 + white * 0.3
        }
        // Paper tint is corrected per page; only small differences are evened out.
        if !gainOutlier && c.gains != (1, 1, 1) && gains != (1, 1, 1) {
            c.gains = (c.gains.0 * 0.7 + gains.0 * 0.3, c.gains.1 * 0.7 + gains.1 * 0.3, c.gains.2 * 0.7 + gains.2 * 0.3)
        }
        return before != c
    }

    static func median(_ list: [ImageProcessor.ColorAnalysis]) -> ToneProfile? {
        guard !list.isEmpty else { return nil }
        func med(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
        return ToneProfile(gains: (med(list.map { $0.gains.0 }), med(list.map { $0.gains.1 }), med(list.map { $0.gains.2 })),
                           black: med(list.map(\.black)),
                           white: med(list.map(\.white)))
    }

    /// Samples up to 12 pages (skipping covers) to build the profile.
    static func build(for pages: [PageItem], settings: ProcessingSettings) -> ToneProfile? {
        let body = pages.filter { !$0.isCover }
        guard body.count >= 3 else { return nil }
        let inner = body.count > 6 ? Array(body[1..<(body.count - 1)]) : body
        let n = min(12, inner.count)
        let picks = (0..<n).map { inner[$0 * inner.count / n] }
        var analyses: [ImageProcessor.ColorAnalysis] = []
        var insets: [(Double, Double, Double, Double)] = []
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: picks.count) { i in
            autoreleasepool {
                // Same decode and analysis path as ImageProcessor.process, so the numbers compare
                // (an ImageIO thumbnail rings around ink and reads a wider range than the page has).
                guard let cg = PageLoader.image(for: picks[i].source, settings: settings) else { return }
                var ci = CIImage(cgImage: cg)
                if settings.flattenLighting { ci = ImageProcessor.flattenIllumination(ci) }
                guard let px = ImageProcessor.analysisSample(ci) else { return }
                let a = ImageProcessor.analyzeColor(px, settings: settings)
                var inset: (Double, Double, Double, Double)?
                let e = ci.extent
                if settings.autoCrop, e.height >= e.width {
                    // A page with nothing to trim counts as zero margin.
                    let box = ImageProcessor.detectContentBox(of: ci) ?? e
                    inset = (Double((box.minX - e.minX) / e.width), Double((box.minY - e.minY) / e.height),
                             Double((e.maxX - box.maxX) / e.width), Double((e.maxY - box.maxY) / e.height))
                }
                lock.lock(); analyses.append(a); if let inset { insets.append(inset) }; lock.unlock()
            }
        }
        guard var profile = median(analyses) else { return nil }
        if insets.count >= 3 {
            func med(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
            profile.cropInsets = (med(insets.map(\.0)), med(insets.map(\.1)), med(insets.map(\.2)), med(insets.map(\.3)))
        }
        return profile
    }
}

struct ProcessResult {
    var images: [CGImage]
    var deskewAngle: Double = 0
    var cropped: Bool = false
    var isGrayscale: Bool = false
    var wasSplit: Bool = false
    var wasRotated: Bool = false
    var stripCount: Int = 0
    var whiteBalanced: Bool = false
    var lightingFlattened: Bool = false
    var toneMatched: Bool = false

    var summary: String {
        var parts: [String] = []
        if abs(deskewAngle) > 0.001 { parts.append(L("Deskewed %@°", String(format: "%.2f", deskewAngle))) }
        if cropped { parts.append(L("Borders cropped")) }
        if lightingFlattened { parts.append(L("Lighting evened")) }
        if whiteBalanced { parts.append(L("White balanced")) }
        if toneMatched { parts.append(L("Tone matched to volume")) }
        parts.append(isGrayscale ? L("Grayscale") : L("Color"))
        if wasRotated { parts.append(L("Spread rotated")) }
        if wasSplit { parts.append(L("Spread split into 2 pages")) }
        if stripCount > 0 { parts.append(L("Split into %d screens for the small screen", stripCount)) }
        if let first = images.first { parts.append("\(first.width)×\(first.height)") }
        return parts.joined(separator: " · ")
    }
}

enum ImageProcessor {
    static let workingSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    static let graySpace = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)!

    /// Working in gamma-encoded sRGB so the analysis numbers (computed on 8-bit sRGB samples)
    /// map 1:1 onto the Core Image filters.
    static let context = CIContext(options: [
        .workingColorSpace: workingSpace,
        .outputColorSpace: workingSpace,
        .cacheIntermediates: false,
    ])

    static let white = CIImage(color: CIColor(red: 1, green: 1, blue: 1))

    // MARK: Pipeline

    /// - Parameters:
    ///   - profile: volume-wide tone reference, used to keep pages consistent.
    ///   - isCover: covers skip deskew, crop, split and tone matching.
    ///   - isFirstPage: the book's first page (usually the cover) is never cut into panels.
    static func process(_ input: CGImage, settings rawSettings: ProcessingSettings,
                        profile: ToneProfile? = nil, isCover: Bool = false,
                        isFirstPage: Bool = false) -> ProcessResult {
        var settings = rawSettings
        if isCover {
            settings.deskew = false
            settings.autoCrop = false
            settings.spreadMode = .keep
            settings.flattenLighting = false
            if settings.colorMode != .grayscale { settings.colorMode = .auto }
        }
        var result = ProcessResult(images: [])
        var img = CIImage(cgImage: input)
        let extent0 = img.extent

        // 0. Even out uneven scanner lighting (shadows near the spine, darker corners).
        if settings.flattenLighting {
            img = flattenIllumination(img)
            result.lightingFlattened = true
        }
        guard let sample = analysisSample(img) else {
            return ProcessResult(images: [input])
        }

        // 1. Colour analysis (paper colour, levels, grayscale detection)
        var color = analyzeColor(sample, settings: settings)
        if let profile, settings.uniformTone, !isCover {
            result.toneMatched = profile.harmonize(&color)
        }
        let gray: Bool
        switch settings.colorMode {
        case .auto: gray = color.isGrayscale
        case .grayscale: gray = true
        case .color: gray = false
        }
        result.isGrayscale = gray
        result.whiteBalanced = color.gains != (1, 1, 1)

        // 2. White balance + levels in one colour matrix
        let s = 1.0 / max(0.05, color.white - color.black)
        let needsMatrix = color.gains != (1, 1, 1) || color.black > 0.001 || color.white < 0.999
        if needsMatrix {
            img = img.applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: color.gains.0 * s, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: color.gains.1 * s, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: color.gains.2 * s, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1),
                "inputBiasVector": CIVector(x: -color.black * s, y: -color.black * s, z: -color.black * s, w: 0),
            ]).applyingFilter("CIColorClamp")
        }

        // 3. Midtone gamma (>1 darkens screentones, good for e-ink)
        if abs(settings.midtoneGamma - 1) > 0.01 {
            img = img.applyingFilter("CIGammaAdjust", parameters: ["inputPower": settings.midtoneGamma])
        }

        // 3b. Contrast and saturation
        if gray || abs(settings.contrast - 1) > 0.01 {
            img = img.applyingFilter("CIColorControls", parameters: [
                kCIInputSaturationKey: gray ? 0.0 : 1.0,
                kCIInputContrastKey: settings.contrast,
                kCIInputBrightnessKey: 0.0,
            ]).applyingFilter("CIColorClamp")
        }

        // 3c. Clarity = local contrast (large-radius unsharp mask)
        if settings.clarity > 0.01 {
            let radius = max(extent0.width, extent0.height) * 0.012
            img = img.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [
                    kCIInputRadiusKey: radius,
                    kCIInputIntensityKey: settings.clarity * 0.8,
                ])
                .cropped(to: extent0)
                .applyingFilter("CIColorClamp")
        }

        // 4. Deskew
        if settings.deskew {
            let angle = detectSkew(sample)
            if angle != 0 {
                result.deskewAngle = angle
                let rad = -angle * .pi / 180  // sample is y-down, Core Image is y-up
                let cx = extent0.midX, cy = extent0.midY
                let t = CGAffineTransform(translationX: cx, y: cy).rotated(by: rad).translatedBy(x: -cx, y: -cy)
                img = img.transformed(by: t).composited(over: white).cropped(to: extent0)
            }
        }

        // 5. Auto crop (analysed on the corrected image) + margin
        var page = img
        if settings.autoCrop, var box = detectContentBox(of: img) {
            // Crop like the rest of the volume: never more than the volume's typical margin, so a
            // page with a small drawing on lots of white is not blown up larger than its neighbours.
            // (Never less than the page's own blank border either, so no artwork is cut.)
            if let m = profile?.cropInsets, extent0.height >= extent0.width {
                let e = extent0
                let l = min(box.minX - e.minX, CGFloat(m.0) * e.width)
                let b = min(box.minY - e.minY, CGFloat(m.1) * e.height)
                let r = min(e.maxX - box.maxX, CGFloat(m.2) * e.width)
                let t = min(e.maxY - box.maxY, CGFloat(m.3) * e.height)
                box = CGRect(x: e.minX + l, y: e.minY + b, width: e.width - l - r, height: e.height - b - t)
            }
            let m = settings.cropMarginPercent / 100 * max(box.width, box.height)
            let rect = box.insetBy(dx: -m, dy: -m).intersection(extent0.insetBy(dx: -m, dy: -m)).integral
            page = img.composited(over: white).cropped(to: rect)
            result.cropped = true
        }

        // 6. Double-page spreads: split, rotate, both, or keep
        var pages = [page]
        let r = page.extent
        let target = Double(settings.targetWidth) / Double(max(1, settings.targetHeight))
        let isSpread = r.width > r.height * 1.1 && target < 1  // only on portrait screens
        if isSpread && settings.spreadMode != .keep {
            var out: [CIImage] = []
            if settings.spreadMode == .rotate || settings.spreadMode == .both {
                // The half read first ends up on top: right half for manga, left half for comics.
                let angle: CGFloat = settings.readingDirection == .rtl ? .pi / 2 : -.pi / 2
                out.append(page.transformed(by: CGAffineTransform(rotationAngle: angle)))
                result.wasRotated = true
            }
            if settings.spreadMode == .split || settings.spreadMode == .both {
                let half = (r.width / 2).rounded()
                let left = page.cropped(to: CGRect(x: r.minX, y: r.minY, width: half, height: r.height))
                let right = page.cropped(to: CGRect(x: r.minX + half, y: r.minY, width: r.width - half, height: r.height))
                out += settings.readingDirection == .rtl ? [right, left] : [left, right]
                result.wasSplit = true
            }
            pages = out
        }

        // 6b. Small screens (Xteink X4, BOOX Palma): read upright, panel by panel. Lettering is found with
        // text recognition; panels share a screen while their lettering stays readable, a small
        // panel full of small lettering gets a screen of its own, and no panel is cut.
        var wholePage = Set<Int>()   // pieces and overviews: shown whole, never trimmed to fill
        if settings.smallScreenStrips && settings.isSmallScreen && !isCover {
            let sw = Double(min(settings.targetWidth, settings.targetHeight))
            let sh = Double(max(settings.targetWidth, settings.targetHeight))
            let white = CIImage(color: .white)
            var out: [CIImage] = []
            for p in pages {
                let e = p.extent
                guard let sample = analysisSample(p) else { out.append(p); continue }
                let lum = sample.luminance()
                // Covers and big pictures without dialogue stay whole.
                if isFirstPage {
                    wholePage.insert(out.count)
                    out.append(p)
                    continue
                }
                let letters = PanelSplitter.lettering(lum: lum, width: sample.width, height: sample.height)
                if PanelSplitter.isSingleImage(lum: lum, width: sample.width, height: sample.height, letters: letters) {
                    wholePage.insert(out.count)
                    out.append(p)
                    continue
                }
                let screens = PanelSplitter.textScreens(lum: lum, width: sample.width, height: sample.height,
                                                        rtl: settings.readingDirection == .rtl,
                                                        screen: (sw, sh), letters: letters,
                                                        letterTarget: settings.letterTargetPixels)
                guard screens.count > 1 else { out.append(p); continue }
                if settings.stripOverviewPage { wholePage.insert(out.count); out.append(p) }
                let fx = Double(e.width) / Double(sample.width), fy = Double(e.height) / Double(sample.height)
                for scr in screens {
                    // Canvas in page pixels at the largest piece scale k (screen px per page px);
                    // smaller-scale pieces are shrunk to fit it. finalize then enlarges by k.
                    let k = (scr.pieces.map { $0.scale }.max() ?? 1) / fx
                    let cw = sw / k, ch = sh / k, gap = 10 / k
                    var placed: [(CIImage, Double, Double)] = []   // image at origin, width, height
                    for (r, sc) in scr.pieces {
                        let c = CGRect(x: Double(e.minX) + r.x0 * fx, y: Double(e.maxY) - r.y1 * fy,
                                       width: r.w * fx, height: r.h * fy).integral.intersection(e)
                        let f = (sc / fx) / k
                        let img = p.cropped(to: c)
                            .transformed(by: CGAffineTransform(translationX: -c.minX, y: -c.minY))
                            .transformed(by: CGAffineTransform(scaleX: f, y: f))
                        placed.append((img, Double(c.width) * f, Double(c.height) * f))
                    }
                    let total = placed.reduce(0) { $0 + $1.2 } + gap * Double(placed.count - 1)
                    var top = (ch + total) / 2
                    var canvas = white.cropped(to: CGRect(x: 0, y: 0, width: cw, height: ch))
                    for (img, w, h) in placed {
                        canvas = img.transformed(by: CGAffineTransform(translationX: (cw - w) / 2, y: top - h))
                            .composited(over: canvas)
                        top -= h + gap
                    }
                    wholePage.insert(out.count)
                    out.append(canvas.cropped(to: CGRect(x: 0, y: 0, width: cw, height: ch)))
                }
                result.stripCount += screens.count
            }
            pages = out
        }

        // 7. Resize for the target screen and render
        var whole = settings
        if whole.fitMode == .fill { whole.fitMode = .pad }
        result.images = pages.enumerated().compactMap { i, p in
            finalize(p, settings: wholePage.contains(i) ? whole : settings, gray: gray)
        }
        if result.images.isEmpty { result.images = [input] }
        return result
    }

    /// The small copy every analysis (colour, levels, deskew, volume tone profile) is measured on.
    static func analysisSample(_ img: CIImage) -> PixelSample? {
        let e = img.extent
        guard e.width >= 1, e.height >= 1 else { return nil }
        let s = min(1, 1000 / max(e.width, e.height))
        let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        guard let cg = context.createCGImage(small, from: small.extent.integral) else { return nil }
        return PixelSample(cgImage: cg, maxSide: 1000)
    }

    private static func finalize(_ page: CIImage, settings: ProcessingSettings, gray: Bool) -> CGImage? {
        var e = page.extent
        guard e.width >= 1, e.height >= 1 else { return nil }
        var im = page.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
        let tw = Double(settings.targetWidth), th = Double(settings.targetHeight)
        // A source much smaller than the screen: enlarge it 4× with the comic AI model first,
        // then shrink to the screen below, instead of stretching blurry pixels.
        if settings.aiUpscale && gray && min(tw / Double(e.width), th / Double(e.height)) > Upscaler.minimumScale,
           let up = Upscaler.upscale(im, extent: CGRect(origin: .zero, size: e.size)) {
            im = up
            e = up.extent
        }
        let fitScale = min(tw / Double(e.width), th / Double(e.height))
        let coverScale = max(tw / Double(e.width), th / Double(e.height))
        var scale = fitScale
        if settings.fitMode == .fill {
            // Grow until the screen is covered, trimming at most `fillMaxTrimPercent` of the page;
            // whatever is still uncovered becomes a thin white edge.
            let maxGrow = 1 / max(0.5, 1 - settings.fillMaxTrimPercent / 100)
            scale = min(coverScale, fitScale * maxGrow)
        }
        if !settings.allowUpscale { scale = min(scale, 1) }

        let outW = max(1, (Double(e.width) * scale).rounded())
        let outH = max(1, (Double(e.height) * scale).rounded())
        var outRect = CGRect(x: 0, y: 0, width: outW, height: outH)

        if abs(scale - 1) > 0.001 {
            im = im.clampedToExtent()
                .applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: scale,
                    kCIInputAspectRatioKey: 1.0,
                ])
                .cropped(to: outRect)
        }
        if settings.sharpen && scale < 0.98 {
            im = im.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.0, kCIInputIntensityKey: 0.35])
                .cropped(to: outRect)
        } else if settings.sharpen && scale > 1.02 {
            // A source smaller than the screen is enlarged; restore some edge contrast so text
            // doesn't look soft. The radius grows with the enlargement.
            im = im.clampedToExtent()
                .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: min(3.0, 1.2 * scale),
                                                              kCIInputIntensityKey: 0.5])
                .cropped(to: outRect)
        }
        if settings.fitMode != .fit {
            // Centre on an exact screen-sized page (negative offsets trim the overflow).
            let dx = ((tw - outW) / 2).rounded(), dy = ((th - outH) / 2).rounded()
            im = im.transformed(by: CGAffineTransform(translationX: dx, y: dy))
            outRect = CGRect(x: 0, y: 0, width: tw, height: th)
        }
        im = im.composited(over: white).cropped(to: outRect)

        if gray {
            guard let cg = context.createCGImage(im, from: outRect, format: .L8, colorSpace: graySpace) else { return nil }
            return settings.grayLevels >= 2 && settings.grayLevels < 256 ? quantize(cg, levels: settings.grayLevels) : cg
        }
        return context.createCGImage(im, from: outRect, format: .RGBA8, colorSpace: workingSpace)
    }

    /// Reduces a grayscale page to `levels` evenly spaced grey levels (e-ink screens show 16).
    /// Fewer distinct values remove scan noise in flat areas, so the JPEG gets smaller.
    static func quantize(_ image: CGImage, levels: Int) -> CGImage {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: graySpace, bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let base = ctx.data else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let n = Double(levels - 1)
        let lut: [UInt8] = (0..<256).map { v in UInt8((Double(v) / 255 * n).rounded() / n * 255) }
        let rowBytes = ctx.bytesPerRow
        let px = base.bindMemory(to: UInt8.self, capacity: rowBytes * h)
        lut.withUnsafeBufferPointer { t in
            for y in 0..<h {
                let row = px + y * rowBytes
                for x in 0..<w { row[x] = t[Int(row[x])] }
            }
        }
        return ctx.makeImage() ?? image
    }

    // MARK: Lighting

    /// Which way CIBlendKernel.divide divides, checked once on a 1-pixel test.
    private static let divideIsBackgroundOverForeground: Bool = {
        let fg = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bg = CIImage(color: CIColor(red: 0.25, green: 0.25, blue: 0.25)).cropped(to: CGRect(x: 0, y: 0, width: 1, height: 1))
        guard let out = CIBlendKernel.divide.apply(foreground: fg, background: bg),
              let cg = context.createCGImage(out, from: CGRect(x: 0, y: 0, width: 1, height: 1)),
              let px = PixelSample(cgImage: cg, maxSide: 1) else { return true }
        // bg/fg = 0.5 (≈128), fg/bg = 2 → clamps to 255
        return px.rgba[0] < 200
    }()

    /// Divides the page by a smooth estimate of the paper brightness, so shading from the
    /// scanner or the book's curve becomes as bright as the best-lit paper on the page.
    ///
    /// The paper level is measured per tile and fitted with a smooth (cubic) surface, robustly:
    /// tiles clearly darker than the surface are content (grey fills, low-res screentone, black
    /// areas) and are left out, so such areas keep their tone instead of being bleached.
    /// Only relative shading is removed (the brightest paper stays as it is, at most 2× lift);
    /// mapping paper to white is left to the levels step.
    static func flattenIllumination(_ img: CIImage) -> CIImage {
        let e = img.extent
        guard e.width >= 32, e.height >= 32 else { return img }
        let s = min(1, 512 / max(e.width, e.height))
        let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        guard let cg = context.createCGImage(small, from: small.extent.integral),
              let px = PixelSample(cgImage: cg, maxSide: 512),
              let map = illuminationMap(px, gridSize: 64)
        else { return img }

        let bgFull = map.clampedToExtent()
            .transformed(by: CGAffineTransform(translationX: e.minX, y: e.minY)
                .scaledBy(x: e.width / 64, y: e.height / 64))
            .cropped(to: e)
        let divided = divideIsBackgroundOverForeground
            ? CIBlendKernel.divide.apply(foreground: bgFull, background: img)
            : CIBlendKernel.divide.apply(foreground: img, background: bgFull)
        guard let out = divided else { return img }
        return out.cropped(to: e).applyingFilter("CIColorClamp")
    }

    /// A gridSize×gridSize gray map of relative paper brightness (0.5…1), or nil when the page
    /// has no measurable shading or too little paper to measure it.
    private static func illuminationMap(_ px: PixelSample, gridSize g: Int) -> CIImage? {
        let w = px.width, h = px.height
        let lum = px.luminance()
        let tile = max(6, max(w, h) / 48)
        let tx = w / tile, ty = h / tile
        guard tx >= 6, ty >= 6 else { return nil }

        // Paper level of each tile: 90th percentile of its luminance (screentone counts as paper).
        var z = [Double](repeating: 0, count: tx * ty)
        var buf = [UInt8](repeating: 0, count: tile * tile)
        for j in 0..<ty {
            for i in 0..<tx {
                var k = 0
                for y in (j * tile)..<((j + 1) * tile) {
                    for x in (i * tile)..<((i + 1) * tile) { buf[k] = lum[y * w + x]; k += 1 }
                }
                buf.sort()
                z[j * tx + i] = Double(buf[k * 9 / 10]) / 255
            }
        }
        // Scan shading (spine shadow, a darker edge or corner) runs across the whole page, so it
        // is modelled as column profile × row profile. Each profile point is a high percentile
        // over a full column/row, so grey fills or black panels that cover only part of a column
        // do not count as shading and keep their tone.
        func high(_ v: [Double]) -> Double { let s = v.sorted(); return s[min(s.count - 1, s.count * 85 / 100)] }
        func smooth(_ v: [Double]) -> [Double] {
            v.indices.map { i in (v[max(0, i - 1)] + 2 * v[i] + v[min(v.count - 1, i + 1)]) / 4 }
        }
        // Shading only darkens toward the page edges and changes gradually: dips in the middle of
        // a profile (a tall grey panel) are filled, and steep drops are limited to 0.12 per tile.
        func envelope(_ v: [Double]) -> [Double] {
            let n = v.count
            var pre = v, suf = v
            for i in 1..<n { pre[i] = max(pre[i - 1], v[i]) }
            for i in stride(from: n - 2, through: 0, by: -1) { suf[i] = max(suf[i + 1], v[i]) }
            var e = (0..<n).map { min(pre[$0], suf[$0]) }
            for i in 1..<n { e[i] = max(e[i], e[i - 1] - 0.12) }
            for i in stride(from: n - 2, through: 0, by: -1) { e[i] = max(e[i], e[i + 1] - 0.12) }
            return e
        }
        let paper = high(z)
        guard paper > 0.3 else { return nil }
        let col = smooth(envelope((0..<tx).map { i in max(paper * 0.5, high((0..<ty).map { z[$0 * tx + i] })) }))
        let rowRaw = (0..<ty).map { j in high((0..<tx).map { z[j * tx + $0] / col[$0] }) }
        let rowTop = max(1e-3, rowRaw.max() ?? 1)
        let row = smooth(envelope(rowRaw.map { max(0.5, $0 / rowTop) }))

        func lerp(_ p: [Double], _ t: Double) -> Double {  // t in tile units, centres at i + 0.5
            let f = min(Double(p.count - 1), max(0, t - 0.5))
            let i = Int(f), r = f - Double(i)
            return i + 1 < p.count ? p[i] * (1 - r) + p[i + 1] * r : p[i]
        }
        var grid = [Double](repeating: 0, count: g * g)
        for y in 0..<g {
            for x in 0..<g {
                let c = lerp(col, (Double(x) + 0.5) / Double(g) * Double(w) / Double(tile))
                let r = lerp(row, (Double(y) + 0.5) / Double(g) * Double(h) / Double(tile))
                grid[y * g + x] = c * r
            }
        }
        let peak = grid.max() ?? 1
        guard peak > 0, (grid.min() ?? peak) / peak < 0.97 else { return nil }  // already even

        // Float RGBA CGImage, row 0 = top of the page.
        var data = [Float](repeating: 1, count: g * g * 4)
        for i in 0..<(g * g) {
            let r = Float(max(0.5, grid[i] / peak))
            data[i * 4] = r; data[i * 4 + 1] = r; data[i * 4 + 2] = r
        }
        let bytes = Data(bytes: data, count: data.count * 4)
        guard let provider = CGDataProvider(data: bytes as CFData),
              let cgMap = CGImage(width: g, height: g, bitsPerComponent: 32, bitsPerPixel: 128,
                                  bytesPerRow: g * 16, space: workingSpace,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue
                                                           | CGBitmapInfo.floatComponents.rawValue
                                                           | CGBitmapInfo.byteOrder32Little.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true,
                                  intent: .defaultIntent)
        else { return nil }
        return CIImage(cgImage: cgMap)
    }

    // MARK: Colour analysis

    struct ColorAnalysis: Equatable {
        static func == (a: ColorAnalysis, b: ColorAnalysis) -> Bool {
            a.gains == b.gains && a.black == b.black && a.white == b.white && a.isGrayscale == b.isGrayscale
        }
        var gains: (Double, Double, Double) = (1, 1, 1)
        var black: Double = 0
        var white: Double = 1
        var isGrayscale = false
    }

    private static func percentile(_ hist: [Int], _ total: Int, _ p: Double) -> Int {
        let target = Int(Double(total) * p)
        var acc = 0
        for i in 0..<256 {
            acc += hist[i]
            if acc >= target { return i }
        }
        return 255
    }

    static func analyzeColor(_ px: PixelSample, settings: ProcessingSettings) -> ColorAnalysis {
        var out = ColorAnalysis()
        let n = px.width * px.height
        let lum = px.luminance()
        var hist = [Int](repeating: 0, count: 256)
        for l in lum { hist[Int(l)] += 1 }

        // Paper colour = average of the brightest 5% of pixels.
        let top = percentile(hist, n, 0.95)
        var sr = 0.0, sg = 0.0, sb = 0.0, c = 0.0
        px.rgba.withUnsafeBufferPointer { p in
            for i in 0..<n where Int(lum[i]) >= top {
                sr += Double(p[i * 4]); sg += Double(p[i * 4 + 1]); sb += Double(p[i * 4 + 2]); c += 1
            }
        }
        if c > 0 && settings.whiteBalance {
            let pr = max(1, sr / c), pg = max(1, sg / c), pb = max(1, sb / c)
            let paperLum = 0.299 * pr + 0.587 * pg + 0.114 * pb
            if paperLum > 90 {
                let m = max(pr, pg, pb)
                func clampGain(_ v: Double) -> Double { min(1.6, max(1.0, v)) }
                let g = (clampGain(m / pr), clampGain(m / pg), clampGain(m / pb))
                // Ignore tiny corrections.
                if max(g.0, g.1, g.2) > 1.015 { out.gains = g }
            }
        }

        // Grayscale detection, measured after white balance so yellowed paper does not count as colour.
        var colorful = 0
        px.rgba.withUnsafeBufferPointer { p in
            for i in 0..<n {
                let r = Double(p[i * 4]) * out.gains.0
                let g = Double(p[i * 4 + 1]) * out.gains.1
                let b = Double(p[i * 4 + 2]) * out.gains.2
                let mx = max(r, g, b), mn = min(r, g, b)
                if mx - mn > 40 && mx > 40 { colorful += 1 }
            }
        }
        out.isGrayscale = Double(colorful) / Double(max(1, n)) < 0.01

        // Levels: black point near the darkest ink, white point at the paper.
        if settings.autoLevels {
            let lum2 = out.gains == (1, 1, 1) ? lum : px.luminance(gains: out.gains)
            var h2 = [Int](repeating: 0, count: 256)
            for l in lum2 { h2[Int(l)] += 1 }
            var black = Double(percentile(h2, n, 0.005)) / 255 + 0.02
            var white = Double(percentile(h2, n, 0.995)) / 255 - 0.03
            black = min(black, 0.30)
            white = max(white, 0.55)
            if white - black < 0.25 { black = 0; white = 1 }
            out.black = max(0, black)
            out.white = min(1, white)
        }
        return out
    }

    // MARK: Deskew (projection profile on dark pixels)

    /// Tilt of a scanned page in degrees (0 = leave it alone).
    ///
    /// Only a real scanner tilt is corrected: it turns horizontal and vertical lines by the
    /// same angle, so the row and column profiles must agree. Slanted panels, speed lines or
    /// a tilted drawing sharpen only one of them and are left alone. A two-page spread is
    /// measured per half; when the halves disagree (the book's spine curves them opposite
    /// ways) nothing is rotated.
    static func detectSkew(_ px: PixelSample, maxAngle: Double = 3) -> Double {
        let w = px.width, h = px.height
        let lum = px.luminance()
        if w > h * 11 / 10 {
            let r = skewAngle(lum: lum, width: w, x0: w / 2, x1: w, height: h, maxAngle: maxAngle)
            let l = skewAngle(lum: lum, width: w, x0: 0, x1: w / 2, height: h, maxAngle: maxAngle)
            if r == 0 && l == 0 { return 0 }
            guard abs(r - l) <= 0.3 else { return 0 }
            let a = (r + l) / 2
            return abs(a) < 0.15 ? 0 : (a * 100).rounded() / 100
        }
        let a = skewAngle(lum: lum, width: w, x0: 0, x1: w, height: h, maxAngle: maxAngle)
        return abs(a) < 0.15 ? 0 : a
    }

    /// Projection-profile tilt of the columns x0..<x1 (dark pixels only).
    private static func skewAngle(lum: [UInt8], width w: Int, x0: Int, x1: Int, height h: Int,
                                  maxAngle: Double) -> Double {
        let pw = x1 - x0
        var xs: [Float] = []
        var ys: [Float] = []
        xs.reserveCapacity(pw * h / 8)
        ys.reserveCapacity(pw * h / 8)
        // Skip a 2% frame so scanner edges do not dominate.
        let mx = pw / 50, my = h / 50
        for y in my..<(h - my) {
            for x in (x0 + mx)..<(x1 - mx) where lum[y * w + x] < 110 {
                xs.append(Float(x - x0)); ys.append(Float(y))
            }
        }
        guard xs.count > 500 else { return 0 }
        if xs.count > 160_000 {
            let step = xs.count / 160_000 + 1
            xs = stride(from: 0, to: xs.count, by: step).map { xs[$0] }
            ys = stride(from: 0, to: ys.count, by: step).map { ys[$0] }
        }
        let offset = (pw + h) * 2
        let binCount = offset * 2 + 2

        var cache: [Int: (rows: Double, cols: Double)] = [:]
        func score(_ deg: Double) -> (rows: Double, cols: Double) {
            let key = Int((deg * 1000).rounded())
            if let c = cache[key] { return c }
            let a = deg * .pi / 180
            let c = Float(cos(a)), s = Float(sin(a))
            var rows = [Int32](repeating: 0, count: binCount)
            var cols = [Int32](repeating: 0, count: binCount)
            let off = Float(offset)
            xs.withUnsafeBufferPointer { xp in
                ys.withUnsafeBufferPointer { yp in
                    for i in 0..<xp.count {
                        let x = xp[i], y = yp[i]
                        rows[Int(x * s + y * c + off)] += 1
                        cols[Int(x * c - y * s + off)] += 1
                    }
                }
            }
            var r = 0.0, q = 0.0
            for v in rows where v > 0 { r += Double(v) * Double(v) }
            for v in cols where v > 0 { q += Double(v) * Double(v) }
            cache[key] = (r, q)
            return (r, q)
        }
        func best(_ f: (Double) -> Double) -> (angle: Double, gain: Double) {
            let base = f(0)
            var bestAngle = 0.0, bestScore = base
            for deg in stride(from: -maxAngle, through: maxAngle, by: 0.5) where deg != 0 {
                let sc = f(deg)
                if sc > bestScore { bestScore = sc; bestAngle = deg }
            }
            let coarse = bestAngle
            for deg in stride(from: coarse - 0.5, through: coarse + 0.5, by: 0.05) {
                let sc = f(deg)
                if sc > bestScore { bestScore = sc; bestAngle = deg }
            }
            return (bestAngle, bestScore / max(1, base))
        }
        let both = best { let s = score($0); return s.rows + s.cols }
        guard abs(both.angle) >= 0.1, both.gain >= 1.01 else { return 0 }
        let byRows = best { score($0).rows }.angle
        let byCols = best { score($0).cols }.angle
        // Horizontal and vertical lines must agree, or the "tilt" is in the artwork.
        guard abs(byRows - byCols) <= 0.3, abs(byRows - both.angle) <= 0.3 else { return 0 }
        return (both.angle * 100).rounded() / 100
    }

    // MARK: Auto crop

    /// Returns the content rectangle in the image's Core Image coordinates, or nil when there is nothing to trim.
    static func detectContentBox(of image: CIImage) -> CGRect? {
        let e = image.extent
        let scale = min(1.0, 1000 / max(e.width, e.height))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = context.createCGImage(small.composited(over: white).cropped(to: small.extent),
                                             from: small.extent),
              let px = PixelSample(cgImage: cg, maxSide: 1000)
        else { return nil }
        let w = px.width, h = px.height
        let lum = px.luminance()

        /// A uniform line is blank. A uniformly dark line is a scanner border only while it
        /// touches the page edge: once white paper has been trimmed on that side, a dark line is
        /// artwork (a panel frame, a solid black area) and trimming stops there.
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

        // sample (top-left origin) -> Core Image (bottom-left origin)
        let fx = e.width / CGFloat(w), fy = e.height / CGFloat(h)
        return CGRect(x: e.minX + CGFloat(x0) * fx,
                      y: e.minY + CGFloat(h - y1) * fy,
                      width: CGFloat(x1 - x0) * fx,
                      height: CGFloat(y1 - y0) * fy)
    }
}

enum ImageEncoder {
    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
