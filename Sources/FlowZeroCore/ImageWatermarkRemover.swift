import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

public struct RGBAImage: Sendable {
    public var data: [UInt8]
    public let width: Int
    public let height: Int

    public init(data: [UInt8], width: Int, height: Int) {
        self.data = data
        self.width = width
        self.height = height
    }
}

public struct WatermarkBox: Sendable, Equatable {
    public let x: Int
    public let y: Int
    public let width: Int
    public let height: Int
    public let ncc: Float
    public let gain: Float
}

public struct ImageRemovalResult: Sendable {
    public let applied: Bool
    public let clean: Bool
    public let reason: String?
    public let variantId: String?
    public let touched: Int
    public let ncc: Float
    public let mode: String?
    public let threshold: Float?
    public let gain: Float?
    public let pos: WatermarkBox?
    public let detections: [WatermarkBox]
}

private struct DetectionCandidate {
    let x: Int
    let y: Int
    let ncc: Float
    let gradNcc: Float
    let mask: AlphaMask
    let mode: String
    var threshold: Float
}

public enum ImageWatermarkRemover {

    // MARK: - File I/O

    public static func processFile(at inputURL: URL, outputURL: URL? = nil) throws -> (outputURL: URL, result: ImageRemovalResult) {
        let targetURL = outputURL ?? MediaInspector.outputURL(for: inputURL)
        var rgba = try loadRGBA(from: inputURL)
        let result = process(&rgba)

        if result.applied {
            try saveRGBA(rgba, to: targetURL, sourceURL: inputURL)
            return (targetURL, result)
        }
        return (inputURL, result)
    }

    public static func hasWatermark(at url: URL) -> Bool {
        guard let rgba = try? loadRGBA(from: url) else { return false }
        return detect(rgba).applied
    }

    public static func detect(_ image: RGBAImage) -> ImageRemovalResult {
        let W = image.width
        let H = image.height
        guard W > 0, H > 0, image.data.count == W * H * 4 else {
            return ImageRemovalResult(applied: false, clean: false, reason: "invalid_image", variantId: nil, touched: 0, ncc: -1, mode: nil, threshold: nil, gain: nil, pos: nil, detections: [])
        }
        let scan = detectCandidates(image)
        guard let primary = scan.detections.first else {
            return ImageRemovalResult(
                applied: false,
                clean: false,
                reason: "watermark_not_found",
                variantId: nil,
                touched: 0,
                ncc: scan.bestNcc,
                mode: scan.mode,
                threshold: scan.threshold,
                gain: nil,
                pos: nil,
                detections: []
            )
        }
        let boxes = scan.detections.map {
            WatermarkBox(x: $0.x, y: $0.y, width: $0.mask.width, height: $0.mask.height, ncc: $0.ncc, gain: 1.0)
        }
        return ImageRemovalResult(
            applied: true,
            clean: false,
            reason: nil,
            variantId: "v8-detector-only",
            touched: 0,
            ncc: primary.ncc,
            mode: scan.detections.count > 1 ? "multi-region-scan" : primary.mode,
            threshold: scan.threshold,
            gain: nil,
            pos: boxes[0],
            detections: boxes
        )
    }

    public static func loadRGBA(from url: URL) throws -> RGBAImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw NSError(domain: "FlowZeroCore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cannot open image: \(url.lastPathComponent)"])
        }
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceCreateThumbnailFromImageAlways: false
        ]
        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary) else {
            throw NSError(domain: "FlowZeroCore", code: 2, userInfo: [NSLocalizedDescriptionKey: "Cannot decode image: \(url.lastPathComponent)"])
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? Int) ?? 1

        let orientedImage = applyOrientation(cgImage, orientation: orientation)
        let w = orientedImage.width
        let h = orientedImage.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: &buffer,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            throw NSError(domain: "FlowZeroCore", code: 3, userInfo: [NSLocalizedDescriptionKey: "Cannot create CGContext"])
        }
        ctx.draw(orientedImage, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Un-premultiply RGB so exact unblend math matches straight RGBA pixels
        for i in stride(from: 0, to: buffer.count, by: 4) {
            let a = buffer[i + 3]
            if a > 0 && a < 255 {
                let scale = 255.0 / Float(a)
                buffer[i] = clampByte(Int((Float(buffer[i]) * scale).rounded()))
                buffer[i + 1] = clampByte(Int((Float(buffer[i + 1]) * scale).rounded()))
                buffer[i + 2] = clampByte(Int((Float(buffer[i + 2]) * scale).rounded()))
            }
        }

        return RGBAImage(data: buffer, width: w, height: h)
    }

    public static func saveRGBA(_ image: RGBAImage, to url: URL, sourceURL: URL? = nil) throws {
        var buffer = image.data
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.last.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let data = Data(buffer)
        guard let provider = CGDataProvider(data: data as CFData),
              let cgImage = CGImage(
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            // Fallback using premultiplied CGContext if non-premultiplied CGImage fails
            let premulInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            for i in stride(from: 0, to: buffer.count, by: 4) {
                let a = Float(buffer[i + 3]) / 255.0
                if a < 1.0 {
                    buffer[i] = clampByte(Int((Float(buffer[i]) * a).rounded()))
                    buffer[i + 1] = clampByte(Int((Float(buffer[i + 1]) * a).rounded()))
                    buffer[i + 2] = clampByte(Int((Float(buffer[i + 2]) * a).rounded()))
                }
            }
            guard let ctx = CGContext(
                data: &buffer,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: image.width * 4,
                space: colorSpace,
                bitmapInfo: premulInfo
            ), let fallbackImg = ctx.makeImage() else {
                throw NSError(domain: "FlowZeroCore", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to build output CGImage"])
            }
            try writeCGImage(fallbackImg, to: url, sourceURL: sourceURL)
            return
        }
        try writeCGImage(cgImage, to: url, sourceURL: sourceURL)
    }

    private static func writeCGImage(_ cgImage: CGImage, to url: URL, sourceURL: URL?) throws {
        let ext = url.pathExtension.lowercased()
        let utType: CFString
        switch ext {
        case "jpg", "jpeg":
            utType = UTType.jpeg.identifier as CFString
        case "heic", "heif":
            utType = UTType.heic.identifier as CFString
        case "webp":
            // macOS ImageIO supports reading WebP; writing falls back to PNG if WebP encoder unavailable
            utType = (UTType("org.webmproject.webp")?.identifier as CFString?) ?? (UTType.png.identifier as CFString)
        default:
            utType = UTType.png.identifier as CFString
        }

        let finalURL: URL
        if ext == "webp", CGImageDestinationCreateWithURL(url as CFURL, utType, 1, nil) == nil {
            finalURL = url.deletingPathExtension().appendingPathExtension("png")
        } else {
            finalURL = url
        }

        guard let dest = CGImageDestinationCreateWithURL(finalURL as CFURL, utType, 1, nil) else {
            throw NSError(domain: "FlowZeroCore", code: 5, userInfo: [NSLocalizedDescriptionKey: "Cannot create image destination: \(finalURL.lastPathComponent)"])
        }

        let props: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.95
        ]
        CGImageDestinationAddImage(dest, cgImage, props as CFDictionary)
        if !CGImageDestinationFinalize(dest) {
            throw NSError(domain: "FlowZeroCore", code: 6, userInfo: [NSLocalizedDescriptionKey: "Failed to write image: \(finalURL.lastPathComponent)"])
        }
    }

    private static func applyOrientation(_ image: CGImage, orientation: Int) -> CGImage {
        guard orientation > 1 && orientation <= 8 else { return image }
        let w = image.width
        let h = image.height
        let swapped = orientation >= 5
        let outW = swapped ? h : w
        let outH = swapped ? w : h
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(data: nil, width: outW, height: outH, bitsPerComponent: 8, bytesPerRow: outW * 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return image
        }
        var transform = CGAffineTransform.identity
        switch orientation {
        case 2:
            transform = CGAffineTransform(translationX: CGFloat(outW), y: 0).scaledBy(x: -1, y: 1)
        case 3:
            transform = CGAffineTransform(translationX: CGFloat(outW), y: CGFloat(outH)).rotated(by: .pi)
        case 4:
            transform = CGAffineTransform(translationX: 0, y: CGFloat(outH)).scaledBy(x: 1, y: -1)
        case 5:
            transform = CGAffineTransform(translationX: CGFloat(outW), y: 0).rotated(by: .pi / 2).scaledBy(x: 1, y: -1)
        case 6:
            transform = CGAffineTransform(translationX: 0, y: CGFloat(outH)).rotated(by: -.pi / 2)
        case 7:
            transform = CGAffineTransform(translationX: 0, y: CGFloat(outH)).rotated(by: -.pi / 2).scaledBy(x: 1, y: -1)
        case 8:
            transform = CGAffineTransform(translationX: CGFloat(outW), y: 0).rotated(by: .pi / 2)
        default:
            break
        }
        ctx.concatenate(transform)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? image
    }

    // MARK: - Core V8 Detector + V7 Restoration

    public static func process(_ image: inout RGBAImage) -> ImageRemovalResult {
        let W = image.width
        let H = image.height
        guard W > 0, H > 0, image.data.count == W * H * 4 else {
            return ImageRemovalResult(applied: false, clean: false, reason: "invalid_image", variantId: nil, touched: 0, ncc: -1, mode: nil, threshold: nil, gain: nil, pos: nil, detections: [])
        }

        let scan = detectCandidates(image)
        let detections = scan.detections
        let detectionMode = scan.mode
        let requiredThreshold = scan.threshold

        if detections.isEmpty {
            return ImageRemovalResult(
                applied: false,
                clean: false,
                reason: "watermark_not_found",
                variantId: nil,
                touched: 0,
                ncc: scan.bestNcc,
                mode: detectionMode,
                threshold: requiredThreshold,
                gain: nil,
                pos: nil,
                detections: []
            )
        }

        var touched = 0
        var appliedDetections: [WatermarkBox] = []
        for det in detections {
            let gain = estimateUnblendGain(image: image, mask: det.mask, x: det.x, y: det.y)
            if det.mask.width <= 26 {
                touched += applySmallStarInpaint(&image, mask: det.mask, posX: det.x, posY: det.y)
            } else {
                touched += applyUnblend(&image, mask: det.mask, posX: det.x, posY: det.y)
                if det.mask.width > 26 && det.mask.width != 48 {
                    _ = applyScaledRimRepair(&image, mask: det.mask, posX: det.x, posY: det.y)
                }
                if det.mask.width >= 85 {
                    applyScaledInteriorGrainMatch(&image, mask: det.mask, posX: det.x, posY: det.y)
                }
                applyAdaptiveDenoise(&image, mask: det.mask, posX: det.x, posY: det.y)
            }
            appliedDetections.append(WatermarkBox(x: det.x, y: det.y, width: det.mask.width, height: det.mask.height, ncc: det.ncc, gain: gain))
        }

        let primary = appliedDetections[0]
        return ImageRemovalResult(
            applied: true,
            clean: true,
            reason: nil,
            variantId: "v8-detector-v7-restore",
            touched: touched,
            ncc: primary.ncc,
            mode: detections.count > 1 ? "multi-region-scan" : detections[0].mode,
            threshold: requiredThreshold,
            gain: primary.gain,
            pos: primary,
            detections: appliedDetections
        )
    }

    private static func detectCandidates(_ image: RGBAImage) -> (detections: [DetectionCandidate], mode: String, threshold: Float, bestNcc: Float) {
        let W = image.width
        let H = image.height
        let shortSide = min(W, H)
        let baseMask = AlphaMask.base48
        var mask = baseMask
        if shortSide >= 2500 {
            let k = shortSide >= 5000 ? 4 : 2
            mask = mask.resized(toWidth: mask.width * k, height: mask.height * k)
        }

        let lum = getLuma(image)
        var pos = locate(image: image, lum: lum, mask: mask)
        var detectionMode = "strict"
        var requiredThreshold = WatermarkProfiles.nccThreshold
        let exactMargin = WatermarkProfiles.imageMargins["\(W)x\(H)"]
        var detections: [DetectionCandidate] = []

        if let exactMargin {
            requiredThreshold = WatermarkProfiles.exactProfileNccThreshold
            let expectedX = W - mask.width - exactMargin
            let expectedY = H - mask.height - exactMargin
            let strictAtMicroScanEdge = pos.map { abs($0.x - expectedX) >= 2 || abs($0.y - expectedY) >= 2 } ?? false

            if let p = pos, p.ncc >= requiredThreshold, !strictAtMicroScanEdge {
                detections = [DetectionCandidate(x: p.x, y: p.y, ncc: p.ncc, gradNcc: 0, mask: mask, mode: "strict", threshold: requiredThreshold)]
            } else {
                let bounded = locateExactProfileBounded(image: image, lum: lum, baseMask: baseMask, margin: exactMargin)
                requiredThreshold = WatermarkProfiles.exactProfileFallbackThreshold
                detectionMode = "exact-bounded"
                if let b = bounded, b.ncc >= requiredThreshold {
                    pos = (b.x, b.y, b.ncc)
                    mask = b.mask
                    detections = [DetectionCandidate(x: b.x, y: b.y, ncc: b.ncc, gradNcc: 0, mask: b.mask, mode: "exact-bounded", threshold: requiredThreshold)]
                } else {
                    let prop = locateProportionalAnchor(image: image, lum: lum, baseMask: baseMask)
                    let propAccepted = prop.map {
                        ($0.gradNcc >= WatermarkProfiles.proportionalGradThreshold && $0.ncc >= WatermarkProfiles.proportionalMinNcc) ||
                        $0.ncc >= WatermarkProfiles.exactProfileFallbackThreshold
                    } ?? false

                    if let prop, propAccepted {
                        pos = (prop.x, prop.y, prop.ncc)
                        mask = prop.mask
                        detectionMode = "proportional-anchor"
                        requiredThreshold = WatermarkProfiles.proportionalGradThreshold
                        detections = [DetectionCandidate(x: prop.x, y: prop.y, ncc: prop.ncc, gradNcc: prop.gradNcc, mask: prop.mask, mode: "proportional-anchor", threshold: requiredThreshold)]
                    } else if let p = pos, p.ncc >= WatermarkProfiles.exactProfileTrustFloor {
                        requiredThreshold = WatermarkProfiles.exactProfileTrustFloor
                        detectionMode = "exact-anchor-trusted"
                        pos = (expectedX, expectedY, p.ncc)
                        detections = [DetectionCandidate(x: expectedX, y: expectedY, ncc: p.ncc, gradNcc: 0, mask: mask, mode: detectionMode, threshold: requiredThreshold)]
                    }
                }
            }
        } else {
            let prop = locateProportionalAnchor(image: image, lum: lum, baseMask: baseMask)
            let propAccepted = prop.map {
                ($0.gradNcc >= WatermarkProfiles.proportionalGradThreshold && $0.ncc >= WatermarkProfiles.proportionalMinNcc) ||
                $0.ncc >= WatermarkProfiles.robustNccThreshold
            } ?? false

            if let prop, propAccepted {
                pos = (prop.x, prop.y, prop.ncc)
                mask = prop.mask
                detectionMode = "proportional-anchor"
                requiredThreshold = WatermarkProfiles.proportionalGradThreshold
                detections = [DetectionCandidate(x: prop.x, y: prop.y, ncc: prop.ncc, gradNcc: prop.gradNcc, mask: prop.mask, mode: "proportional-anchor", threshold: requiredThreshold)]
            } else {
                let robust = locateRobust(image: image, lum: lum, baseMask: baseMask)
                requiredThreshold = WatermarkProfiles.robustNccThreshold
                if let robust, pos == nil || robust.ncc > pos!.ncc {
                    pos = (robust.x, robust.y, robust.ncc)
                    mask = robust.mask
                    detectionMode = robust.mode
                } else {
                    detectionMode = "strict-low-confidence"
                }

                let seed: DetectionCandidate? = (pos != nil && pos!.ncc >= requiredThreshold)
                    ? DetectionCandidate(x: pos!.x, y: pos!.y, ncc: pos!.ncc, gradNcc: 0, mask: mask, mode: detectionMode, threshold: requiredThreshold)
                    : nil
                detections = locateAllCornerStars(image: image, lum: lum, baseMask: baseMask, seed: seed)
            }
        }

        return (detections, detectionMode, requiredThreshold, pos?.ncc ?? -1)
    }

    // MARK: - Luma & NCC Helpers

    @inline(__always)
    private static func clampByte(_ v: Int) -> UInt8 {
        v < 0 ? 0 : (v > 255 ? 255 : UInt8(v))
    }

    static func getLuma(_ image: RGBAImage) -> [Float] {
        let count = image.width * image.height
        var lum = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let p = i * 4
            lum[i] = 0.299 * Float(image.data[p]) + 0.587 * Float(image.data[p + 1]) + 0.114 * Float(image.data[p + 2])
        }
        return lum
    }

    static func nccAt(lum: [Float], W: Int, mask: AlphaMask, x: Int, y: Int) -> Float {
        let mw = mask.width, mh = mask.height
        if mask.std < 1e-9 { return -1 }

        var s: Float = 0
        var s2: Float = 0
        for j in 0..<mh {
            let row = (y + j) * W + x
            for i in 0..<mw {
                let v = lum[row + i]
                s += v
                s2 += v * v
            }
        }
        let n = Float(mw * mh)
        let mean = s / n
        let std = sqrt(max(1e-9, s2 / n - mean * mean))

        var cov: Float = 0
        for j in 0..<mh {
            let row = (y + j) * W + x
            let mrow = j * mw
            for i in 0..<mw {
                cov += (lum[row + i] - mean) * (mask.data[mrow + i] - mask.mean)
            }
        }
        return cov / (n * std * mask.std)
    }

    static func gradNccAt(lum: [Float], W: Int, H: Int, mask: AlphaMask, x: Int, y: Int, grad: (sx: [Int], sy: [Int], gx: [Float], gy: [Float], norm: Float, step: Int)) -> Float {
        if x < 0 || y < 0 || x + mask.width > W || y + mask.height > H { return -2 }
        if grad.sx.isEmpty || grad.norm < 1e-6 { return -1 }

        var dot: Float = 0
        var pNorm2: Float = 0
        let step = grad.step
        for k in 0..<grad.sx.count {
            let idx = (y + grad.sy[k]) * W + (x + grad.sx[k])
            let px = lum[idx + step] - lum[idx - step]
            let py = lum[idx + step * W] - lum[idx - step * W]
            pNorm2 += px * px + py * py
            dot += px * grad.gx[k] + py * grad.gy[k]
        }
        let pNorm = sqrt(pNorm2)
        if pNorm < 1e-6 { return -1 }
        return dot / (pNorm * grad.norm)
    }

    private static func sampledNccAt(lum: [Float], W: Int, H: Int, mask: AlphaMask, x: Int, y: Int, stride: Int = 2) -> Float {
        let mw = mask.width, mh = mask.height
        if x < 0 || y < 0 || x + mw > W || y + mh > H { return -2 }

        var n: Float = 0
        var sL: Float = 0, sL2: Float = 0, sA: Float = 0, sA2: Float = 0, sLA: Float = 0
        var j = 0
        while j < mh {
            let row = (y + j) * W + x
            let mrow = j * mw
            var i = 0
            while i < mw {
                let lv = lum[row + i]
                let av = mask.data[mrow + i]
                n += 1
                sL += lv; sL2 += lv * lv
                sA += av; sA2 += av * av
                sLA += lv * av
                i += stride
            }
            j += stride
        }
        if n < 16 { return -2 }
        let mL = sL / n, mA = sA / n
        let varL = sL2 / n - mL * mL
        let varA = sA2 / n - mA * mA
        if varL <= 1e-9 || varA <= 1e-9 { return -2 }
        return (sLA / n - mL * mA) / sqrt(varL * varA)
    }

    private static func uniqueInts(_ values: [Double], min minV: Int, max maxV: Int) -> [Int] {
        var set = Set<Int>()
        for v in values where v.isFinite {
            let r = Int(v.rounded())
            if r >= minV && r <= maxV { set.insert(r) }
        }
        return set.sorted()
    }

    private static func candidateMaskSizes(W: Int, H: Int) -> [Int] {
        let shortSide = Double(min(W, H))
        let proportional = 48.0 * shortSide / 768.0
        let maxSize = Int(min(224.0, max(48.0, shortSide * 0.12)).rounded(.down))
        return uniqueInts([
            14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 36, 40, 44, 48,
            56, 64, 72, 80, 96, 112, 128, 144, 160, 192,
            proportional * 0.6,
            proportional * 0.75,
            proportional,
            proportional * 1.25
        ], min: 14, max: max(14, maxSize))
    }

    private static func refineCandidate(lum: [Float], W: Int, H: Int, mask: AlphaMask, startX: Int, startY: Int, radius: Int, step: Int) -> (ncc: Float, x: Int, y: Int) {
        var coarse = (ncc: Float(-2), x: startX, y: startY)
        let sampleStride = mask.width >= 128 ? 4 : (mask.width >= 72 ? 3 : 2)
        var dy = -radius
        while dy <= radius {
            var dx = -radius
            while dx <= radius {
                let x = startX + dx, y = startY + dy
                let score = sampledNccAt(lum: lum, W: W, H: H, mask: mask, x: x, y: y, stride: sampleStride)
                if score > coarse.ncc { coarse = (score, x, y) }
                dx += step
            }
            dy += step
        }

        var best = (ncc: Float(-2), x: startX, y: startY)
        let fineR = max(2, step)
        for center in [(coarse.x, coarse.y), (startX, startY)] {
            for dy in -fineR...fineR {
                for dx in -fineR...fineR {
                    let x = center.0 + dx, y = center.1 + dy
                    if x < 0 || y < 0 || x + mask.width > W || y + mask.height > H { continue }
                    let score = nccAt(lum: lum, W: W, mask: mask, x: x, y: y)
                    if score > best.ncc { best = (score, x, y) }
                }
            }
        }
        return best
    }

    // MARK: - Locators

    private static func locate(image: RGBAImage, lum: [Float], mask: AlphaMask) -> (x: Int, y: Int, ncc: Float)? {
        let W = image.width, H = image.height
        if mask.width > W || mask.height > H { return nil }

        let key = "\(W)x\(H)"
        if let exactMargin = WatermarkProfiles.imageMargins[key] {
            let bx = W - mask.width - exactMargin
            let by = H - mask.height - exactMargin
            var best = (x: bx, y: by, ncc: Float(-2))
            for dy in -2...2 {
                for dx in -2...2 {
                    let x = bx + dx, y = by + dy
                    if x < 0 || y < 0 || x + mask.width > W || y + mask.height > H { continue }
                    let score = nccAt(lum: lum, W: W, mask: mask, x: x, y: y)
                    if score > best.ncc { best = (x, y, score) }
                }
            }
            return best
        }

        var globalBest = (x: 0, y: 0, ncc: Float(-2))
        for m in WatermarkProfiles.fallbackMargins {
            let bx = W - mask.width - m
            let by = H - mask.height - m
            for dy in -8...8 {
                for dx in -8...8 {
                    let x = bx + dx, y = by + dy
                    if x < 0 || y < 0 || x + mask.width > W || y + mask.height > H { continue }
                    let score = nccAt(lum: lum, W: W, mask: mask, x: x, y: y)
                    if score > globalBest.ncc { globalBest = (x, y, score) }
                }
            }
            if globalBest.ncc >= 0.85 { break }
        }
        return globalBest.ncc > -2 ? globalBest : nil
    }

    private static func locateExactProfileBounded(image: RGBAImage, lum: [Float], baseMask: AlphaMask, margin: Int) -> DetectionCandidate? {
        let W = image.width, H = image.height
        let shortSide = min(W, H)
        let scale = shortSide >= 5000 ? 4.0 : (shortSide >= 2500 ? 2.0 : 1.0)
        let nominal = 48.0 * scale
        let sizes = uniqueInts([
            nominal * 0.80, nominal * 0.90, nominal, nominal * 1.10, nominal * 1.20
        ], min: max(14, Int((nominal * 0.75).rounded())), max: Int((nominal * 1.25).rounded()))
        let radius = max(6, min(32, Int((Double(shortSide) * 0.012).rounded())))

        var candidates: [DetectionCandidate] = []
        var best: DetectionCandidate?

        for size in sizes {
            let mask = baseMask.resized(toWidth: size, height: size)
            let bx = W - size - margin
            let by = H - size - margin
            let hit = refineCandidate(lum: lum, W: W, H: H, mask: mask, startX: bx, startY: by, radius: radius, step: 2)
            let cand = DetectionCandidate(x: hit.x, y: hit.y, ncc: hit.ncc, gradNcc: 0, mask: mask, mode: "exact-bounded", threshold: 0)
            candidates.append(cand)
            if best == nil || cand.ncc > best!.ncc { best = cand }
        }

        guard let bestUnwrapped = best else { return nil }
        let nearPeak = candidates
            .filter { $0.ncc >= bestUnwrapped.ncc - 0.02 }
            .sorted { $0.mask.width != $1.mask.width ? $0.mask.width > $1.mask.width : $0.ncc > $1.ncc }
        return nearPeak.first ?? bestUnwrapped
    }

    private static func locateProportionalAnchor(image: RGBAImage, lum: [Float], baseMask: AlphaMask) -> DetectionCandidate? {
        let W = image.width, H = image.height
        let shortSide = min(W, H)
        let baseSize = Int((Double(shortSide) * 48.0 / 720.0).rounded())
        let baseMargin = Int((Double(shortSide) * 96.0 / 720.0).rounded())
        if baseSize < 14 || baseSize > Int((Double(shortSide) * 0.2).rounded()) { return nil }

        let radius = max(12, Int((Double(shortSide) * 0.018).rounded()))
        let bs = Double(baseSize)
        let sizes = uniqueInts([
            bs * 0.92, bs * 0.95, bs * 0.98, bs, bs * 1.02, bs * 1.05, bs * 1.08
        ], min: 14, max: 360)
        let coarseStep = baseSize >= 100 ? 4 : 2

        var best: (x: Int, y: Int, gradNcc: Float, mask: AlphaMask)?
        for size in sizes {
            if size > W || size > H { continue }
            let mask = baseMask.resized(toWidth: size, height: size)
            let grad = mask.computeGrad()
            let bx = max(0, min(W - size, W - size - baseMargin))
            let by = max(0, min(H - size, H - size - baseMargin))

            var coarse = (gradNcc: Float(-2), x: bx, y: by)
            var dy = -radius
            while dy <= radius {
                var dx = -radius
                while dx <= radius {
                    let x = bx + dx, y = by + dy
                    let score = gradNccAt(lum: lum, W: W, H: H, mask: mask, x: x, y: y, grad: grad)
                    if score > coarse.gradNcc { coarse = (score, x, y) }
                    dx += coarseStep
                }
                dy += coarseStep
            }

            var fine = coarse
            for dy in -coarseStep...coarseStep {
                for dx in -coarseStep...coarseStep {
                    let x = coarse.x + dx, y = coarse.y + dy
                    let score = gradNccAt(lum: lum, W: W, H: H, mask: mask, x: x, y: y, grad: grad)
                    if score > fine.gradNcc { fine = (score, x, y) }
                }
            }

            if best == nil || fine.gradNcc > best!.gradNcc {
                best = (fine.x, fine.y, fine.gradNcc, mask)
            }
        }

        guard var b = best else { return nil }
        let fineSizes = uniqueInts([
            Double(b.mask.width - 2), Double(b.mask.width - 1),
            Double(b.mask.width + 1), Double(b.mask.width + 2)
        ], min: 14, max: 360)

        for sz in fineSizes {
            if sz > W || sz > H { continue }
            let mask = baseMask.resized(toWidth: sz, height: sz)
            let grad = mask.computeGrad()
            for dy in -3...3 {
                for dx in -3...3 {
                    let x = b.x + dx, y = b.y + dy
                    let score = gradNccAt(lum: lum, W: W, H: H, mask: mask, x: x, y: y, grad: grad)
                    if score > b.gradNcc {
                        b = (x, y, score, mask)
                    }
                }
            }
        }

        if b.gradNcc <= -1.5 { return nil }
        let ncc = nccAt(lum: lum, W: W, mask: b.mask, x: b.x, y: b.y)
        return DetectionCandidate(x: b.x, y: b.y, ncc: ncc, gradNcc: b.gradNcc, mask: b.mask, mode: "proportional-anchor", threshold: 0)
    }

    private static func locateRobust(image: RGBAImage, lum: [Float], baseMask: AlphaMask) -> DetectionCandidate? {
        let W = image.width, H = image.height
        let shortSide = min(W, H)
        let exactMargin = WatermarkProfiles.imageMargins["\(W)x\(H)"]
        let sizes = candidateMaskSizes(W: W, H: H)

        var marginCandidates: [Double] = WatermarkProfiles.fallbackMargins.map(Double.init)
        if let exactMargin { marginCandidates.insert(Double(exactMargin), at: 0) }
        marginCandidates.append(contentsOf: [
            Double(shortSide) * 0.035,
            Double(shortSide) * 0.05,
            Double(shortSide) * 0.07,
            Double(shortSide) * 0.09,
            Double(shortSide) * 0.12,
            Double(shortSide) * 0.15
        ])
        let margins = uniqueInts(marginCandidates, min: 8, max: max(8, Int((Double(shortSide) * 0.20).rounded())))

        var best = DetectionCandidate(x: 0, y: 0, ncc: -2, gradNcc: 0, mask: baseMask, mode: "robust", threshold: 0)
        var candidates: [DetectionCandidate] = []

        for size in sizes {
            let mask = baseMask.resized(toWidth: size, height: size)
            let radius = max(5, Int((Double(size) * 0.18).rounded()))
            let step = size >= 96 ? 3 : 2
            for margin in margins {
                let bx = W - size - margin
                let by = H - size - margin
                if bx + radius < 0 || by + radius < 0 { continue }
                let hit = refineCandidate(lum: lum, W: W, H: H, mask: mask, startX: bx, startY: by, radius: radius, step: step)
                let cand = DetectionCandidate(x: hit.x, y: hit.y, ncc: hit.ncc, gradNcc: 0, mask: mask, mode: "robust", threshold: 0)
                candidates.append(cand)
                if cand.ncc > best.ncc { best = cand }
            }
        }

        if best.ncc < 0.80 {
            let minMargin = max(8, Int((Double(shortSide) * 0.02).rounded()))
            let maxMargin = Int((Double(shortSide) * 0.18).rounded())
            let gridStep = max(5, Int((Double(shortSide) / 180.0).rounded()))

            for size in sizes {
                let mask = baseMask.resized(toWidth: size, height: size)
                let sampleStride = size >= 128 ? 5 : (size >= 72 ? 3 : 2)
                var coarse = (ncc: Float(-2), x: 0, y: 0)
                var my = minMargin
                while my <= maxMargin {
                    let y = H - size - my
                    var mx = minMargin
                    while mx <= maxMargin {
                        let x = W - size - mx
                        let score = sampledNccAt(lum: lum, W: W, H: H, mask: mask, x: x, y: y, stride: sampleStride)
                        if score > coarse.ncc { coarse = (score, x, y) }
                        mx += gridStep
                    }
                    my += gridStep
                }
                let hit = refineCandidate(lum: lum, W: W, H: H, mask: mask, startX: coarse.x, startY: coarse.y, radius: gridStep + 2, step: 2)
                let cand = DetectionCandidate(x: hit.x, y: hit.y, ncc: hit.ncc, gradNcc: 0, mask: mask, mode: "broad", threshold: 0)
                candidates.append(cand)
                if cand.ncc > best.ncc { best = cand }
            }
        }

        let nearPeak = candidates
            .filter { $0.ncc >= best.ncc - 0.02 }
            .sorted { $0.mask.width != $1.mask.width ? $0.mask.width > $1.mask.width : $0.ncc > $1.ncc }
        return nearPeak.first ?? best
    }

    private static func boxesOverlap(_ a: DetectionCandidate, _ b: DetectionCandidate) -> Bool {
        let ax2 = a.x + a.mask.width, ay2 = a.y + a.mask.height
        let bx2 = b.x + b.mask.width, by2 = b.y + b.mask.height
        let iw = max(0, min(ax2, bx2) - max(a.x, b.x))
        let ih = max(0, min(ay2, by2) - max(a.y, b.y))
        let intersection = iw * ih
        let smaller = min(a.mask.width * a.mask.height, b.mask.width * b.mask.height)
        return smaller > 0 && Double(intersection) / Double(smaller) > 0.28
    }

    private static func locateAllCornerStars(image: RGBAImage, lum: [Float], baseMask: AlphaMask, seed: DetectionCandidate?) -> [DetectionCandidate] {
        let W = image.width, H = image.height
        let shortSide = min(W, H)
        let minRegionSize = shortSide >= 550 ? max(20, Int((Double(shortSide) * 0.032).rounded())) : 14
        let propBase = 48.0 * Double(shortSide) / 768.0
        let maxRegionSize = Int(min(224.0, max(48.0, Double(shortSide) * 0.12)).rounded(.down))
        let sizes = uniqueInts([
            14, 16, 18, 20, 22, 24, 26, 28, 30, 32, 36, 40, 44, 48,
            56, 64, 72, 80, 96, 112, 128, 144, 160, 192,
            propBase, propBase * 0.75, propBase * 0.6
        ], min: minRegionSize, max: max(minRegionSize, maxRegionSize))

        let cornerSpan = max(96, Int((Double(shortSide) * 0.26).rounded()))
        let x0 = max(0, W - cornerSpan)
        let y0 = max(0, H - cornerSpan)
        var all: [DetectionCandidate] = []

        if let seed, seed.mode == "strict", seed.ncc >= 0.62 {
            return [seed]
        }
        if let seed, seed.ncc >= seed.threshold {
            let grad = seed.mask.computeGrad()
            if seed.mask.width > 26 || gradNccAt(lum: lum, W: W, H: H, mask: seed.mask, x: seed.x, y: seed.y, grad: grad) >= 0.65 {
                all.append(seed)
            }
        }

        for size in sizes {
            let mask = baseMask.resized(toWidth: size, height: size)
            let grad = mask.computeGrad()
            let step = max(5, Int((Double(size) / 9.0).rounded()))
            let stride = size >= 112 ? 5 : (size >= 72 ? 4 : 3)
            var coarse: [(ncc: Float, x: Int, y: Int)] = []

            var y = y0
            while y <= H - size - 4 {
                var x = x0
                while x <= W - size - 4 {
                    let score = sampledNccAt(lum: lum, W: W, H: H, mask: mask, x: x, y: y, stride: stride)
                    if score >= 0.34 {
                        coarse.append((score, x, y))
                        coarse.sort { $0.ncc > $1.ncc }
                        if coarse.count > 10 { coarse.removeLast() }
                    }
                    x += step
                }
                y += step
            }

            for hit in coarse {
                let refined = refineCandidate(lum: lum, W: W, H: H, mask: mask, startX: hit.x, startY: hit.y, radius: step + 3, step: 2)
                if refined.ncc >= 0.58 {
                    if gradNccAt(lum: lum, W: W, H: H, mask: mask, x: refined.x, y: refined.y, grad: grad) < 0.65 { continue }
                    all.append(DetectionCandidate(x: refined.x, y: refined.y, ncc: refined.ncc, gradNcc: 0, mask: mask, mode: "region-scan", threshold: 0.58))
                }
            }
        }

        all.sort { $0.ncc != $1.ncc ? $0.ncc > $1.ncc : $0.mask.width > $1.mask.width }
        guard let peak = all.first else { return [] }
        let sameStar = all
            .filter { boxesOverlap(peak, $0) && $0.ncc >= peak.ncc - 0.035 }
            .sorted { $0.mask.width != $1.mask.width ? $0.mask.width > $1.mask.width : $0.ncc > $1.ncc }
        return [sameStar.first ?? peak]
    }

    // MARK: - Restoration Strategies (V7 + Small-Star + Rim + Grain + Dark Denoise)

    public static func applySmallStarInpaint(_ image: inout RGBAImage, mask: AlphaMask, posX: Int, posY: Int) -> Int {
        let W = image.width, H = image.height
        let mw = mask.width, mh = mask.height
        let pad = max(3, Int((Double(min(mw, mh)) * 0.12).rounded()))
        let x0 = max(0, posX - pad), y0 = max(0, posY - pad)
        let x1 = min(W, posX + mw + pad), y1 = min(H, posY + mh + pad)
        let rw = x1 - x0, rh = y1 - y0
        if rw <= 2 || rh <= 2 { return 0 }

        var fillMask = [UInt8](repeating: 0, count: rw * rh)
        var coreMask = [Float](repeating: 0, count: rw * rh)

        let maxAlpha = mask.data.max() ?? 0
        if maxAlpha <= 0 { return 0 }

        for j in 0..<mh {
            for i in 0..<mw {
                let value = mask.data[j * mw + i] / maxAlpha
                if value < 0.08 { continue }
                let rx = posX + i - x0, ry = posY + j - y0
                if rx < 0 || ry < 0 || rx >= rw || ry >= rh { continue }
                coreMask[ry * rw + rx] = value
                fillMask[ry * rw + rx] = 1
            }
        }

        var dilated = fillMask
        for _ in 0..<2 {
            var next = dilated
            for y in 1..<(rh - 1) {
                for x in 1..<(rw - 1) {
                    if dilated[y * rw + x] == 0 { continue }
                    for dy in -1...1 {
                        for dx in -1...1 {
                            next[(y + dy) * rw + x + dx] = 1
                        }
                    }
                }
            }
            dilated = next
        }

        var work = [Float](repeating: 0, count: rw * rh * 3)
        var known = [UInt8](repeating: 0, count: rw * rh)
        for y in 0..<rh {
            for x in 0..<rw {
                let ri = y * rw + x
                let p = ((y0 + y) * W + x0 + x) * 4
                work[ri * 3] = Float(image.data[p])
                work[ri * 3 + 1] = Float(image.data[p + 1])
                work[ri * 3 + 2] = Float(image.data[p + 2])
                known[ri] = dilated[ri] != 0 ? 0 : 1
            }
        }

        for _ in 0..<(rw + rh) {
            var updates: [(Int, Float, Float, Float)] = []
            for y in 1..<(rh - 1) {
                for x in 1..<(rw - 1) {
                    let ri = y * rw + x
                    if known[ri] != 0 { continue }
                    var count = 0
                    var r: Float = 0, g: Float = 0, b: Float = 0
                    for dy in -1...1 {
                        for dx in -1...1 {
                            if dx == 0 && dy == 0 { continue }
                            let ni = (y + dy) * rw + x + dx
                            if known[ni] == 0 { continue }
                            r += work[ni * 3]; g += work[ni * 3 + 1]; b += work[ni * 3 + 2]
                            count += 1
                        }
                    }
                    if count >= 2 {
                        let fc = Float(count)
                        updates.append((ri, r / fc, g / fc, b / fc))
                    }
                }
            }
            if updates.isEmpty { break }
            for (ri, r, g, b) in updates {
                work[ri * 3] = r; work[ri * 3 + 1] = g; work[ri * 3 + 2] = b
                known[ri] = 1
            }
        }

        var changed = 0
        for y in 0..<rh {
            for x in 0..<rw {
                let ri = y * rw + x
                if dilated[ri] == 0 { continue }
                let blend: Float = coreMask[ri] > 0 ? 1.0 : 0.82
                let p = ((y0 + y) * W + x0 + x) * 4
                for c in 0..<3 {
                    let v = Float(image.data[p + c]) * (1 - blend) + work[ri * 3 + c] * blend
                    image.data[p + c] = clampByte(Int(v.rounded()))
                }
                changed += 1
            }
        }
        return changed
    }

    @discardableResult
    public static func applyUnblend(_ image: inout RGBAImage, mask: AlphaMask, posX: Int, posY: Int, gain: Float = 1.0) -> Int {
        let W = image.width
        let mw = mask.width, mh = mask.height
        var touched = 0
        for j in 0..<mh {
            let row = (posY + j) * W + posX
            for i in 0..<mw {
                let rawAlpha = mask.data[j * mw + i] * gain
                let al = min(WatermarkProfiles.unblendClip, rawAlpha)
                if al <= WatermarkProfiles.unblendMinAlpha { continue }
                let p = (row + i) * 4
                if p < 0 || p + 2 >= image.data.count { continue }
                let inv = 1.0 - al
                let off = al * 255.0
                image.data[p] = clampByte(Int(((Float(image.data[p]) - off) / inv).rounded()))
                image.data[p + 1] = clampByte(Int(((Float(image.data[p + 1]) - off) / inv).rounded()))
                image.data[p + 2] = clampByte(Int(((Float(image.data[p + 2]) - off) / inv).rounded()))
                touched += 1
            }
        }
        return touched
    }

    public static func estimateUnblendGain(image: RGBAImage, mask: AlphaMask, x: Int, y: Int) -> Float {
        let W = image.width
        let mw = mask.width, mh = mask.height

        func scoreAt(_ gain: Float) -> Float {
            var n: Float = 0
            var sL: Float = 0, sL2: Float = 0, sA: Float = 0, sA2: Float = 0, sLA: Float = 0
            for j in 0..<mh {
                let row = (y + j) * W + x
                for i in 0..<mw {
                    let a = min(WatermarkProfiles.unblendClip, mask.data[j * mw + i] * gain)
                    let p = (row + i) * 4
                    let observed = 0.299 * Float(image.data[p]) + 0.587 * Float(image.data[p + 1]) + 0.114 * Float(image.data[p + 2])
                    let corrected = a <= WatermarkProfiles.unblendMinAlpha ? observed : (observed - a * 255.0) / (1.0 - a)
                    let av = mask.data[j * mw + i]
                    n += 1
                    sL += corrected; sL2 += corrected * corrected
                    sA += av; sA2 += av * av
                    sLA += corrected * av
                }
            }
            let mL = sL / n, mA = sA / n
            let varL = sL2 / n - mL * mL
            let varA = sA2 / n - mA * mA
            if varL <= 1e-9 || varA <= 1e-9 { return .infinity }
            return abs((sLA / n - mL * mA) / sqrt(varL * varA))
        }

        var bestGain: Float = 1.0
        var bestScore: Float = .infinity
        var g: Float = 0.10
        while g <= 1.15 {
            let s = scoreAt(g)
            if s < bestScore { bestScore = s; bestGain = g }
            g += 0.025
        }
        let coarse = bestGain
        var fg = max(Float(0.08), coarse - 0.035)
        let fgMax = min(Float(1.18), coarse + 0.035)
        while fg <= fgMax {
            let s = scoreAt(fg)
            if s < bestScore { bestScore = s; bestGain = fg }
            fg += 0.005
        }
        return bestGain
    }

    public static func applyAdaptiveDenoise(_ image: inout RGBAImage, mask: AlphaMask, posX: Int, posY: Int) {
        let W = image.width, H = image.height
        let mw = mask.width, mh = mask.height

        var bgLum: Float = 0
        var bgCount = 0
        for j in 0..<mh {
            for i in 0..<mw {
                if mask.data[j * mw + i] < 0.05 {
                    let p = ((posY + j) * W + (posX + i)) * 4
                    if p < 0 || p + 2 >= image.data.count { continue }
                    bgLum += 0.299 * Float(image.data[p]) + 0.587 * Float(image.data[p + 1]) + 0.114 * Float(image.data[p + 2])
                    bgCount += 1
                }
            }
        }
        let bgMeanLum: Float = bgCount > 0 ? bgLum / Float(bgCount) : 128.0
        if bgMeanLum >= WatermarkProfiles.darkLumThreshold { return }

        let denoiseStrength = 0.90 * (1.0 - bgMeanLum / WatermarkProfiles.darkLumThreshold)
        let r = WatermarkProfiles.bilatRadius
        let roiX0 = max(0, posX - r)
        let roiY0 = max(0, posY - r)
        let roiX1 = min(W, posX + mw + r)
        let roiY1 = min(H, posY + mh + r)
        let roiW = roiX1 - roiX0, roiH = roiY1 - roiY0
        if roiW <= 2 * r || roiH <= 2 * r { return }

        var roiR = [Float](repeating: 0, count: roiW * roiH)
        var roiG = [Float](repeating: 0, count: roiW * roiH)
        var roiB = [Float](repeating: 0, count: roiW * roiH)
        for j in 0..<roiH {
            for i in 0..<roiW {
                let p = ((roiY0 + j) * W + (roiX0 + i)) * 4
                let idx = j * roiW + i
                roiR[idx] = Float(image.data[p])
                roiG[idx] = Float(image.data[p + 1])
                roiB[idx] = Float(image.data[p + 2])
            }
        }

        let kSize = 2 * r + 1
        var spatialW = [Float](repeating: 0, count: kSize * kSize)
        for dj in -r...r {
            for di in -r...r {
                spatialW[(dj + r) * kSize + (di + r)] = exp(-Float(di * di + dj * dj) / WatermarkProfiles.bilatSigmaSpace)
            }
        }

        var filtR = [Float](repeating: 0, count: roiW * roiH)
        var filtG = [Float](repeating: 0, count: roiW * roiH)
        var filtB = [Float](repeating: 0, count: roiW * roiH)

        for j in r..<(roiH - r) {
            for i in r..<(roiW - r) {
                let ci = j * roiW + i
                let cR = roiR[ci], cG = roiG[ci], cB = roiB[ci]
                var wR: Float = 0, wG: Float = 0, wB: Float = 0
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0
                for dj in -r...r {
                    for di in -r...r {
                        let ni = (j + dj) * roiW + (i + di)
                        let sw = spatialW[(dj + r) * kSize + (di + r)]
                        let nR = roiR[ni], nG = roiG[ni], nB = roiB[ni]
                        let rWR = exp(-((nR - cR) * (nR - cR)) / WatermarkProfiles.bilatSigmaRange)
                        let rWG = exp(-((nG - cG) * (nG - cG)) / WatermarkProfiles.bilatSigmaRange)
                        let rWB = exp(-((nB - cB) * (nB - cB)) / WatermarkProfiles.bilatSigmaRange)
                        let fR = sw * rWR, fG = sw * rWG, fB = sw * rWB
                        sumR += nR * fR; sumG += nG * fG; sumB += nB * fB
                        wR += fR; wG += fG; wB += fB
                    }
                }
                filtR[ci] = wR > 1e-9 ? sumR / wR : cR
                filtG[ci] = wG > 1e-9 ? sumG / wG : cG
                filtB[ci] = wB > 1e-9 ? sumB / wB : cB
            }
        }

        for j in 0..<mh {
            for i in 0..<mw {
                let al = mask.data[j * mw + i]
                if al <= 0.03 { continue }
                let gy = posY + j, gx = posX + i
                let ry = gy - roiY0, rx = gx - roiX0
                if ry < r || ry >= roiH - r || rx < r || rx >= roiW - r { continue }
                let ri = ry * roiW + rx
                let blend = min(WatermarkProfiles.bilatMaxBlend, pow(al, 0.8) * denoiseStrength)
                let p = (gy * W + gx) * 4
                let t = 1.0 - blend
                image.data[p] = clampByte(Int((Float(image.data[p]) * t + filtR[ri] * blend).rounded()))
                image.data[p + 1] = clampByte(Int((Float(image.data[p + 1]) * t + filtG[ri] * blend).rounded()))
                image.data[p + 2] = clampByte(Int((Float(image.data[p + 2]) * t + filtB[ri] * blend).rounded()))
            }
        }
    }

    private static func applyScaledRimRepair(_ image: inout RGBAImage, mask: AlphaMask, posX: Int, posY: Int) -> Int {
        let W = image.width, H = image.height
        let mw = mask.width, mh = mask.height
        let dilateRadius = mw >= 80 ? 2 : 1
        let pad = dilateRadius + 4

        let x0 = max(0, posX - pad), y0 = max(0, posY - pad)
        let x1 = min(W, posX + mw + pad), y1 = min(H, posY + mh + pad)
        let rw = x1 - x0, rh = y1 - y0
        if rw < 3 || rh < 3 { return 0 }

        let ox = posX - x0, oy = posY - y0
        var mPad = [Float](repeating: 0, count: rw * rh)
        for j in 0..<mh {
            let py = oy + j
            if py < 0 || py >= rh { continue }
            for i in 0..<mw {
                let px = ox + i
                if px < 0 || px >= rw { continue }
                mPad[py * rw + px] = mask.data[j * mw + i]
            }
        }

        var gx = [Float](repeating: 0, count: rw * rh)
        var gy = [Float](repeating: 0, count: rw * rh)
        var rim = [UInt8](repeating: 0, count: rw * rh)
        for ry in 1..<(rh - 1) {
            let row = ry * rw
            for rx in 1..<(rw - 1) {
                let idx = row + rx
                let alpha = mPad[idx]
                let dx = mPad[idx + 1] - mPad[idx - 1]
                let dy = mPad[idx + rw] - mPad[idx - rw]
                gx[idx] = dx
                gy[idx] = dy
                if (alpha > 0.005 && alpha < 0.22) || (abs(dx) + abs(dy) > 0.05) {
                    rim[idx] = 1
                }
            }
        }

        for _ in 0..<dilateRadius {
            var nextRim = rim
            for ry in 1..<(rh - 1) {
                let row = ry * rw
                for rx in 1..<(rw - 1) {
                    let idx = row + rx
                    if rim[idx] != 0 { continue }
                    if rim[idx - 1] != 0 || rim[idx + 1] != 0 || rim[idx - rw] != 0 || rim[idx + rw] != 0 {
                        nextRim[idx] = 1
                    }
                }
            }
            rim = nextRim
        }

        for rx in 0..<rw {
            rim[rx] = 0
            rim[(rh - 1) * rw + rx] = 0
        }
        for ry in 0..<rh {
            rim[ry * rw] = 0
            rim[ry * rw + rw - 1] = 0
        }

        var rimIndices: [Int] = []
        for idx in 0..<rim.count where rim[idx] != 0 {
            rimIndices.append(idx)
        }
        if rimIndices.isEmpty { return 0 }

        var orig = [Float](repeating: 0, count: rw * rh * 3)
        for ry in 0..<rh {
            let gyPos = y0 + ry
            for rx in 0..<rw {
                let p = (gyPos * W + x0 + rx) * 4
                let wi = (ry * rw + rx) * 3
                orig[wi] = Float(image.data[p])
                orig[wi + 1] = Float(image.data[p + 1])
                orig[wi + 2] = Float(image.data[p + 2])
            }
        }

        var lap = orig
        var next = [Float](repeating: 0, count: rimIndices.count * 3)
        let passes = dilateRadius >= 2 ? 32 : 20
        for _ in 0..<passes {
            for k in 0..<rimIndices.count {
                let idx = rimIndices[k]
                let up = (idx - rw) * 3, down = (idx + rw) * 3
                let left = (idx - 1) * 3, right = (idx + 1) * 3
                let nk = k * 3
                next[nk] = 0.25 * (lap[up] + lap[down] + lap[left] + lap[right])
                next[nk + 1] = 0.25 * (lap[up + 1] + lap[down + 1] + lap[left + 1] + lap[right + 1])
                next[nk + 2] = 0.25 * (lap[up + 2] + lap[down + 2] + lap[left + 2] + lap[right + 2])
            }
            for k in 0..<rimIndices.count {
                let wi = rimIndices[k] * 3
                let nk = k * 3
                lap[wi] = next[nk]
                lap[wi + 1] = next[nk + 1]
                lap[wi + 2] = next[nk + 2]
            }
        }

        var hf = [Float](repeating: 0, count: rw * rh * 3)
        for ry in 1..<(rh - 1) {
            let row = ry * rw
            for rx in 1..<(rw - 1) {
                let idx = row + rx
                if rim[idx] != 0 { continue }
                let wi = idx * 3
                for c in 0..<3 {
                    let sum3x3 =
                        orig[((ry - 1) * rw + rx - 1) * 3 + c] +
                        orig[((ry - 1) * rw + rx) * 3 + c] +
                        orig[((ry - 1) * rw + rx + 1) * 3 + c] +
                        orig[(row + rx - 1) * 3 + c] +
                        orig[wi + c] +
                        orig[(row + rx + 1) * 3 + c] +
                        orig[((ry + 1) * rw + rx - 1) * 3 + c] +
                        orig[((ry + 1) * rw + rx) * 3 + c] +
                        orig[((ry + 1) * rw + rx + 1) * 3 + c]
                    hf[wi + c] = orig[wi + c] - sum3x3 / 9.0
                }
            }
        }

        let dists = dilateRadius >= 2 ? [4, 5, -4, -5, 6] : [3, 4, -3, -4, 5]
        for idx in rimIndices {
            let ry = idx / rw
            let rx = idx - ry * rw
            let wi = idx * 3
            let nx = gx[idx], ny = gy[idx]
            let nlen = hypot(nx, ny)
            let ux = nlen > 1e-4 ? nx / nlen : 1
            let uy = nlen > 1e-4 ? ny / nlen : 0

            let lLum = 0.299 * lap[wi] + 0.587 * lap[wi + 1] + 0.114 * lap[wi + 2]
            var sampleWi = -1
            for dist in dists {
                let sx = Int((Float(rx) + ux * Float(dist)).rounded())
                let sy = Int((Float(ry) + uy * Float(dist)).rounded())
                if sx < 1 || sx >= rw - 1 || sy < 1 || sy >= rh - 1 { continue }
                let sIdx = sy * rw + sx
                if rim[sIdx] != 0 { continue }
                let sWi = sIdx * 3
                let sLum = 0.299 * orig[sWi] + 0.587 * orig[sWi + 1] + 0.114 * orig[sWi + 2]
                let sHfMax = max(abs(hf[sWi]), max(abs(hf[sWi + 1]), abs(hf[sWi + 2])))
                if abs(sLum - lLum) < 45 && sHfMax < 16 {
                    sampleWi = sWi
                    break
                }
            }

            let p = ((y0 + ry) * W + x0 + rx) * 4
            for c in 0..<3 {
                var g = sampleWi >= 0 ? hf[sampleWi + c] : 0
                if g < -22 { g = -22 } else if g > 22 { g = 22 }
                image.data[p + c] = clampByte(Int((lap[wi + c] + g).rounded()))
            }
        }
        return rimIndices.count
    }

    private static func applyScaledInteriorGrainMatch(_ image: inout RGBAImage, mask: AlphaMask, posX: Int, posY: Int, gain: Float = 1.0) {
        let W = image.width
        let mw = mask.width, mh = mask.height
        if mw < 3 || mh < 3 { return }

        var src = [Float](repeating: 0, count: mw * mh * 3)
        for j in 0..<mh {
            let row = (posY + j) * W + posX
            for i in 0..<mw {
                let p = (row + i) * 4
                let si = (j * mw + i) * 3
                src[si] = Float(image.data[p])
                src[si + 1] = Float(image.data[p + 1])
                src[si + 2] = Float(image.data[p + 2])
            }
        }

        for j in 1..<(mh - 1) {
            let row = j * mw
            for i in 1..<(mw - 1) {
                let idx = row + i
                let al = min(WatermarkProfiles.unblendClip, mask.data[idx] * gain)
                if al <= 0.20 { continue }
                let p = ((posY + j) * W + posX + i) * 4
                let si = idx * 3
                let factor = 1.0 - 0.65 * al
                for c in 0..<3 {
                    let sum3x3 =
                        src[((j - 1) * mw + i - 1) * 3 + c] +
                        src[((j - 1) * mw + i) * 3 + c] +
                        src[((j - 1) * mw + i + 1) * 3 + c] +
                        src[(row + i - 1) * 3 + c] +
                        src[si + c] +
                        src[(row + i + 1) * 3 + c] +
                        src[((j + 1) * mw + i - 1) * 3 + c] +
                        src[((j + 1) * mw + i) * 3 + c] +
                        src[((j + 1) * mw + i + 1) * 3 + c]
                    let meanC = sum3x3 / 9.0
                    let hf = src[si + c] - meanC
                    if abs(hf) < 24 {
                        image.data[p + c] = clampByte(Int((meanC + hf * factor).rounded()))
                    }
                }
            }
        }
    }
}
