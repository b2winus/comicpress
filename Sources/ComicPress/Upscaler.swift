import Foundation
import CoreML
import CoreImage
import CoreGraphics

/// 4× enlargement of low-resolution comic pages with Real-ESRGAN's anime model
/// (realesr-animevideov3, BSD-3-Clause, Xintao Wang), converted to Core ML.
///
/// The model takes one grey 256×256 tile (values 0…1) and returns it 1024×1024. Pages are cut
/// into overlapping tiles; each tile's border is thrown away so no seams show. Runs on the
/// Neural Engine / GPU when available. The model ships as ComicUpscaler.mlpackage (compiled
/// on first use and cached) or, from an Xcode build, as ComicUpscaler.mlmodelc.
enum Upscaler {
    /// Only pages that would otherwise be stretched more than this are enlarged with the model.
    static let minimumScale = 1.3
    static let tile = 256
    static let factor = 4
    private static let overlap = 16

    private static let lock = NSLock()
    private static var loaded = false
    private static var model: MLModel?

    private static func loadModel() -> MLModel? {
        lock.lock(); defer { lock.unlock() }
        if loaded { return model }
        loaded = true
        let config = MLModelConfiguration()
        config.computeUnits = .all
        let fm = FileManager.default
        if let compiled = Bundle.main.url(forResource: "ComicUpscaler", withExtension: "mlmodelc") {
            model = try? MLModel(contentsOf: compiled, configuration: config)
            return model
        }
        guard let package = Bundle.main.url(forResource: "ComicUpscaler", withExtension: "mlpackage") else { return nil }
        let version = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "0"
        let cache = (fm.urls(for: .cachesDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory)
            .appendingPathComponent("ComicPress", isDirectory: true)
        let cached = cache.appendingPathComponent("ComicUpscaler-\(version).mlmodelc", isDirectory: true)
        if !fm.fileExists(atPath: cached.path) {
            guard let tmp = try? MLModel.compileModel(at: package) else { return nil }
            try? fm.createDirectory(at: cache, withIntermediateDirectories: true)
            try? fm.removeItem(at: cached)
            if (try? fm.moveItem(at: tmp, to: cached)) == nil {
                model = try? MLModel(contentsOf: tmp, configuration: config)
                return model
            }
        }
        model = try? MLModel(contentsOf: cached, configuration: config)
        return model
    }

    static var isAvailable: Bool { loadModel() != nil }

    /// The grey page enlarged 4×, or nil if the model can't be used.
    static func upscale(_ image: CIImage, extent: CGRect) -> CIImage? {
        let w = Int(extent.width.rounded()), h = Int(extent.height.rounded())
        guard w >= 8, h >= 8, w * h <= 4_000_000, let model = loadModel() else { return nil }

        // Grey pixels, top row first.
        var src = [UInt8](repeating: 255, count: w * h)
        let space = CGColorSpaceCreateDeviceGray()
        guard let cg = ImageProcessor.context.createCGImage(image, from: CGRect(x: 0, y: 0, width: w, height: h),
                                                            format: .L8, colorSpace: space) else { return nil }
        // CGContext memory starts at the top row.
        let ok = src.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }

        let t = tile, f = factor, step = t - 2 * overlap
        let ow = w * f, oh = h * f
        var dst = [UInt8](repeating: 255, count: ow * oh)
        guard let input = try? MLMultiArray(shape: [1, 1, NSNumber(value: t), NSNumber(value: t)], dataType: .float32) else {
            return nil
        }
        let inPtr = input.dataPointer.bindMemory(to: Float.self, capacity: t * t)

        // Tile origins: every `step` pixels, the last tile flush with the edge.
        func origins(_ n: Int) -> [Int] {
            if n <= t { return [0] }
            var o = Array(stride(from: 0, to: n - t, by: step))
            o.append(n - t)
            return o
        }
        for ty in origins(h) {
            for tx in origins(w) {
                // Fill the tile; past the page edge, repeat the last row/column.
                for y in 0..<t {
                    let sy = min(h - 1, ty + y)
                    for x in 0..<t {
                        let sx = min(w - 1, tx + x)
                        inPtr[y * t + x] = Float(src[sy * w + sx]) / 255
                    }
                }
                guard let provider = try? MLDictionaryFeatureProvider(dictionary: ["input": MLFeatureValue(multiArray: input)]),
                      let result = try? predict(model, provider),
                      let out = result.featureValue(for: "output")?.multiArrayValue,
                      out.dataType == .float32 else { return nil }
                let ot = t * f
                // Rows may be padded (Neural Engine buffers): use the array's own strides.
                let rs = out.strides[2].intValue, cs = out.strides[3].intValue
                let outPtr = out.dataPointer.bindMemory(to: Float.self, capacity: rs * ot)
                // Keep the tile's inside; at the page edges keep everything up to the edge.
                let x0 = tx == 0 ? 0 : overlap, y0 = ty == 0 ? 0 : overlap
                let x1 = min(t, w - tx), y1 = min(t, h - ty)
                let xe = tx + t >= w ? x1 : t - overlap, ye = ty + t >= h ? y1 : t - overlap
                for y in (y0 * f)..<(ye * f) {
                    let dy = ty * f + y
                    guard dy < oh else { break }
                    for x in (x0 * f)..<(xe * f) {
                        let dx = tx * f + x
                        guard dx < ow else { break }
                        let v = outPtr[y * rs + x * cs] * 255
                        dst[dy * ow + dx] = UInt8(max(0, min(255, v.rounded())))
                    }
                }
            }
        }
        guard let provider = CGDataProvider(data: Data(dst) as CFData),
              let cg = CGImage(width: ow, height: oh, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: ow,
                               space: space, bitmapInfo: CGBitmapInfo(rawValue: 0), provider: provider,
                               decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: cg)
    }

    /// Core ML predictions on one model are serialised; pages still process in parallel otherwise.
    private static let predictLock = NSLock()
    private static func predict(_ model: MLModel, _ input: MLFeatureProvider) throws -> MLFeatureProvider {
        predictLock.lock(); defer { predictLock.unlock() }
        return try model.prediction(from: input)
    }
}
