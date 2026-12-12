import Foundation
import AVFoundation
import CoreVideo
import CoreMedia
import CoreGraphics

public struct VideoRemovalProgress: Sendable {
    public let frame: Int
    public let totalFrames: Int
    public let percent: Double
}

public struct VideoRemovalResult: Sendable {
    public let outputURL: URL
    public let applied: Bool
    public let framesProcessed: Int
    public let width: Int
    public let height: Int
    public let anchor: VideoAnchor
}

public enum VideoWatermarkRemover {

    public static func hasWatermark(at url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return false }
        let secs = duration.seconds
        guard secs.isFinite, secs > 0 else { return false }

        let sampleSeconds: [Double] = [
            min(0.1, secs * 0.1),
            secs * 0.35,
            secs * 0.70
        ]

        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = .zero
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.25, preferredTimescale: 600)

        for t in sampleSeconds {
            let cmTime = CMTime(seconds: t, preferredTimescale: 600)
            if let cgImage = try? generator.copyCGImage(at: cmTime, actualTime: nil),
               let rgba = cgImageToRGBA(cgImage),
               detectWatermark(in: rgba) {
                return true
            }
        }
        return false
    }

    public static func detectWatermark(in image: RGBAImage) -> Bool {
        let W = image.width, H = image.height
        guard W > 0, H > 0, image.data.count == W * H * 4 else { return false }

        let baseAnchor = WatermarkProfiles.videoAnchor(width: W, height: H)
        let mask = AlphaMask.base48.resized(toWidth: baseAnchor.width, height: baseAnchor.height)
        guard mask.width <= W, mask.height <= H else { return false }

        let lum = ImageWatermarkRemover.getLuma(image)
        let grad = mask.computeGrad()

        var bestNcc: Float = -2
        var bestX = baseAnchor.x
        var bestY = baseAnchor.y

        var dy = -12
        while dy <= 12 {
            var dx = -12
            while dx <= 12 {
                let x = baseAnchor.x + dx
                let y = baseAnchor.y + dy
                if x >= 0, y >= 0, x + mask.width <= W, y + mask.height <= H {
                    let score = ImageWatermarkRemover.nccAt(lum: lum, W: W, mask: mask, x: x, y: y)
                    if score > bestNcc {
                        bestNcc = score
                        bestX = x
                        bestY = y
                    }
                }
                dx += 2
            }
            dy += 2
        }

        let refineX = bestX
        let refineY = bestY
        for fdy in -2...2 {
            for fdx in -2...2 {
                let x = refineX + fdx
                let y = refineY + fdy
                if x >= 0, y >= 0, x + mask.width <= W, y + mask.height <= H {
                    let score = ImageWatermarkRemover.nccAt(lum: lum, W: W, mask: mask, x: x, y: y)
                    if score > bestNcc {
                        bestNcc = score
                        bestX = x
                        bestY = y
                    }
                }
            }
        }

        let gradScore = ImageWatermarkRemover.gradNccAt(lum: lum, W: W, H: H, mask: mask, x: bestX, y: bestY, grad: grad)
        return bestNcc >= 0.35 || (gradScore >= 0.42 && bestNcc >= 0.15)
    }

    private static func cgImageToRGBA(_ cgImage: CGImage) -> RGBAImage? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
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
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        return RGBAImage(data: buffer, width: w, height: h)
    }

    public static func processFile(
        at inputURL: URL,
        outputURL: URL? = nil,
        onProgress: (@Sendable (VideoRemovalProgress) -> Void)? = nil
    ) async throws -> VideoRemovalResult {
        let targetURL = outputURL ?? MediaInspector.outputURL(for: inputURL)
        let asset = AVURLAsset(url: inputURL)

        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "FlowZeroCore", code: 10, userInfo: [NSLocalizedDescriptionKey: "No video track found in \(inputURL.lastPathComponent)"])
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let preferredTransform = try await videoTrack.load(.preferredTransform)
        let nominalFrameRate = try await videoTrack.load(.nominalFrameRate)
        let estimatedDataRate = try await videoTrack.load(.estimatedDataRate)
        let duration = try await asset.load(.duration)

        let codedW = max(1, Int(abs(naturalSize.width).rounded()))
        let codedH = max(1, Int(abs(naturalSize.height).rounded()))
        let displaySize = naturalSize.applying(preferredTransform)
        let displayW = max(1, Int(abs(displaySize.width).rounded()))
        let displayH = max(1, Int(abs(displaySize.height).rounded()))

        // Calculate anchor in display coordinates, then map to coded buffer coordinates if rotated
        var anchor = WatermarkProfiles.videoAnchor(width: displayW, height: displayH)
        if displayW != codedW || displayH != codedH {
            anchor = mapDisplayAnchorToCoded(anchor, displayW: displayW, displayH: displayH, codedW: codedW, codedH: codedH, transform: preferredTransform)
        }

        let mask = AlphaMask.base48.resized(toWidth: anchor.width, height: anchor.height)
        let totalFrames = max(1, Int((duration.seconds * Double(max(1, nominalFrameRate))).rounded()))

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("flowzero_\(UUID().uuidString)")
            .appendingPathExtension(targetURL.pathExtension.isEmpty ? "mp4" : targetURL.pathExtension)

        defer {
            try? FileManager.default.removeItem(at: tempURL)
        }

        let reader = try AVAssetReader(asset: asset)
        let readerVideoSettings: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        let videoOutput = AVAssetReaderTrackOutput(track: videoTrack, outputSettings: readerVideoSettings)
        videoOutput.alwaysCopiesSampleData = false
        guard reader.canAdd(videoOutput) else {
            throw NSError(domain: "FlowZeroCore", code: 11, userInfo: [NSLocalizedDescriptionKey: "Cannot attach video reader output"])
        }
        reader.add(videoOutput)

        let fileType: AVFileType = targetURL.pathExtension.lowercased() == "mov" ? .mov : .mp4
        let writer = try AVAssetWriter(outputURL: tempURL, fileType: fileType)

        let targetBitrate = max(1_500_000, Int(estimatedDataRate > 0 ? estimatedDataRate : Float(codedW * codedH * 4)))
        let videoWriterSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: codedW,
            AVVideoHeightKey: codedH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
            ]
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoWriterSettings)
        videoInput.expectsMediaDataInRealTime = false
        videoInput.transform = preferredTransform

        let pixelAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: codedW,
                kCVPixelBufferHeightKey as String: codedH
            ]
        )

        guard writer.canAdd(videoInput) else {
            throw NSError(domain: "FlowZeroCore", code: 12, userInfo: [NSLocalizedDescriptionKey: "Cannot attach video writer input"])
        }
        writer.add(videoInput)

        var audioReader: AVAssetReader?
        var audioOutput: AVAssetReaderTrackOutput?
        var audioInput: AVAssetWriterInput?
        if let audioTrack = try await asset.loadTracks(withMediaType: .audio).first {
            let aReader = try AVAssetReader(asset: asset)
            let formatDescs = try await audioTrack.load(.formatDescriptions)
            let formatHint = formatDescs.first
            var isAAC = false
            var sampleRate: Double = 48_000
            var channelCount: Int = 2

            if let desc = formatHint,
               let asbdPtr = CMAudioFormatDescriptionGetStreamBasicDescription(desc) {
                let asbd = asbdPtr.pointee
                isAAC = asbd.mFormatID == kAudioFormatMPEG4AAC
                if asbd.mSampleRate > 0 { sampleRate = asbd.mSampleRate }
                if asbd.mChannelsPerFrame > 0 { channelCount = Int(asbd.mChannelsPerFrame) }
            }

            if isAAC, let hint = formatHint {
                let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: nil)
                let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: hint)
                aIn.expectsMediaDataInRealTime = false
                if aReader.canAdd(aOut) && writer.canAdd(aIn) {
                    aReader.add(aOut)
                    writer.add(aIn)
                    audioReader = aReader
                    audioOutput = aOut
                    audioInput = aIn
                }
            }

            if audioInput == nil {
                let pcmSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
                let aacSettings: [String: Any] = [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVSampleRateKey: sampleRate,
                    AVNumberOfChannelsKey: channelCount,
                    AVEncoderBitRateKey: 192_000
                ]
                let aOut = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: pcmSettings)
                let aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
                aIn.expectsMediaDataInRealTime = false
                if aReader.canAdd(aOut) && writer.canAdd(aIn) {
                    aReader.add(aOut)
                    writer.add(aIn)
                    audioReader = aReader
                    audioOutput = aOut
                    audioInput = aIn
                }
            }
        }

        guard reader.startReading() else {
            throw reader.error ?? NSError(domain: "FlowZeroCore", code: 13, userInfo: [NSLocalizedDescriptionKey: "Failed to start AVAssetReader"])
        }
        if let aReader = audioReader, !aReader.startReading() {
            reader.cancelReading()
            throw aReader.error ?? NSError(domain: "FlowZeroCore", code: 15, userInfo: [NSLocalizedDescriptionKey: "Failed to start audio AVAssetReader"])
        }
        guard writer.startWriting() else {
            reader.cancelReading()
            audioReader?.cancelReading()
            throw writer.error ?? NSError(domain: "FlowZeroCore", code: 14, userInfo: [NSLocalizedDescriptionKey: "Failed to start AVAssetWriter"])
        }
        writer.startSession(atSourceTime: .zero)

        let alignedAnchorBox = LockedAnchorBox(anchor)

        // Process video & audio on dedicated serial queues with separate AVAssetReaders
        let box = SendableAVBox(
            reader: reader,
            audioReader: audioReader,
            writer: writer,
            videoOutput: videoOutput,
            videoInput: videoInput,
            pixelAdaptor: pixelAdaptor,
            audioOutput: audioOutput,
            audioInput: audioInput
        )
        let frameCount = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
            let group = DispatchGroup()
            let errorBox = LockedErrorBox()
            let counter = LockedIntBox(0)

            group.enter()
            let videoQueue = DispatchQueue(label: "com.flowzero.video.write")
            box.videoInput.requestMediaDataWhenReady(on: videoQueue) {
                while box.videoInput.isReadyForMoreMediaData {
                    if Task.isCancelled {
                        box.reader.cancelReading()
                        box.videoInput.markAsFinished()
                        group.leave()
                        return
                    }
                    guard let sampleBuffer = box.videoOutput.copyNextSampleBuffer() else {
                        box.videoInput.markAsFinished()
                        group.leave()
                        return
                    }
                    let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
                    if let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) {
                        var currentAnchor = alignedAnchorBox.get()
                        if counter.get() == 0 {
                            currentAnchor = autoAlignVideoAnchor(pixelBuffer: pixelBuffer, baseAnchor: currentAnchor, mask: mask)
                            alignedAnchorBox.set(currentAnchor)
                        }
                        processPixelBufferInPlace(pixelBuffer, mask: mask, anchor: currentAnchor)
                        box.pixelAdaptor.append(pixelBuffer, withPresentationTime: pts)
                        let processedFrames = counter.increment()
                        let pct = min(99.0, (Double(processedFrames) / Double(totalFrames)) * 100.0)
                        onProgress?(VideoRemovalProgress(frame: processedFrames, totalFrames: totalFrames, percent: pct))
                    }
                }
            }

            if box.audioOutput != nil, let aIn = box.audioInput {
                group.enter()
                let audioQueue = DispatchQueue(label: "com.flowzero.audio.write")
                aIn.requestMediaDataWhenReady(on: audioQueue) {
                    guard let audioOut = box.audioOutput, let audioIn = box.audioInput else {
                        group.leave()
                        return
                    }
                    while audioIn.isReadyForMoreMediaData {
                        if Task.isCancelled {
                            box.audioReader?.cancelReading()
                            audioIn.markAsFinished()
                            group.leave()
                            return
                        }
                        guard let sample = audioOut.copyNextSampleBuffer() else {
                            audioIn.markAsFinished()
                            group.leave()
                            return
                        }
                        if !audioIn.append(sample) {
                            if let err = box.writer.error { errorBox.set(err) }
                            audioIn.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                if let err = errorBox.get() ?? box.reader.error ?? box.audioReader?.error {
                    continuation.resume(throwing: err)
                    return
                }
                box.writer.finishWriting {
                    if let err = box.writer.error {
                        continuation.resume(throwing: err)
                    } else {
                        let processedFrames = counter.get()
                        onProgress?(VideoRemovalProgress(frame: processedFrames, totalFrames: max(1, processedFrames), percent: 100.0))
                        continuation.resume(returning: processedFrames)
                    }
                }
            }
        }

        if FileManager.default.fileExists(atPath: targetURL.path) {
            try FileManager.default.removeItem(at: targetURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: targetURL)

        return VideoRemovalResult(
            outputURL: targetURL,
            applied: frameCount > 0,
            framesProcessed: frameCount,
            width: displayW,
            height: displayH,
            anchor: alignedAnchorBox.get()
        )
    }

    // MARK: - ROI PixelBuffer Processing

    private static func mapDisplayAnchorToCoded(
        _ displayAnchor: VideoAnchor,
        displayW: Int,
        displayH: Int,
        codedW: Int,
        codedH: Int,
        transform: CGAffineTransform
    ) -> VideoAnchor {
        // Compute bottom-right center in display space, map inversely to coded buffer space
        let rect = CGRect(x: displayAnchor.x, y: displayAnchor.y, width: displayAnchor.width, height: displayAnchor.height)
        let fullTransform = transform.concatenating(
            CGAffineTransform(translationX: transform.tx < 0 ? CGFloat(displayW) : 0, y: transform.ty < 0 ? CGFloat(displayH) : 0)
        )
        let inverted = fullTransform.inverted()
        let mapped = rect.applying(inverted)
        let x = max(0, min(codedW - displayAnchor.width, Int(mapped.minX.rounded())))
        let y = max(0, min(codedH - displayAnchor.height, Int(mapped.minY.rounded())))
        return VideoAnchor(x: x, y: y, width: displayAnchor.width, height: displayAnchor.height, marginX: displayAnchor.marginX, marginY: displayAnchor.marginY)
    }

    private static func autoAlignVideoAnchor(pixelBuffer: CVPixelBuffer, baseAnchor: VideoAnchor, mask: AlphaMask) -> VideoAnchor {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard let baseAddr = CVPixelBufferGetBaseAddress(pixelBuffer) else { return baseAnchor }
        let W = CVPixelBufferGetWidth(pixelBuffer)
        let H = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = baseAddr.assumingMemoryBound(to: UInt8.self)

        var bestScore: Float = -.infinity
        var bestDx = 0
        var bestDy = 0
        let searchRadius = 12
        let mw = mask.width, mh = mask.height

        var dy = -searchRadius
        while dy <= searchRadius {
            var dx = -searchRadius
            while dx <= searchRadius {
                let cx = baseAnchor.x + dx
                let cy = baseAnchor.y + dy
                if cx >= 0 && cx + mw < W && cy >= 0 && cy + mh < H {
                    var score: Float = 0
                    var j = 4
                    while j < mh - 4 {
                        var i = 4
                        while i < mw - 4 {
                            let al = mask.data[j * mw + i]
                            if al >= 0.15 {
                                let p = (cy + j) * bytesPerRow + (cx + i) * 4
                                // BGRA layout
                                let b = Float(ptr[p])
                                let g = Float(ptr[p + 1])
                                let r = Float(ptr[p + 2])
                                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                                score += lum * al
                            }
                            i += 2
                        }
                        j += 2
                    }
                    if score > bestScore {
                        bestScore = score
                        bestDx = dx
                        bestDy = dy
                    }
                }
                dx += 2
            }
            dy += 2
        }

        return VideoAnchor(
            x: baseAnchor.x + bestDx,
            y: baseAnchor.y + bestDy,
            width: baseAnchor.width,
            height: baseAnchor.height,
            marginX: baseAnchor.marginX,
            marginY: baseAnchor.marginY,
            autoAligned: true,
            dx: bestDx,
            dy: bestDy
        )
    }

    private static func processPixelBufferInPlace(_ pixelBuffer: CVPixelBuffer, mask: AlphaMask, anchor: VideoAnchor) {
        CVPixelBufferLockBaseAddress(pixelBuffer, [])
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

        guard let baseAddr = CVPixelBufferGetBaseAddress(pixelBuffer) else { return }
        let W = CVPixelBufferGetWidth(pixelBuffer)
        let H = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = baseAddr.assumingMemoryBound(to: UInt8.self)

        let pad = 4
        let roiX0 = max(0, anchor.x - pad)
        let roiY0 = max(0, anchor.y - pad)
        let roiX1 = min(W, anchor.x + anchor.width + pad)
        let roiY1 = min(H, anchor.y + anchor.height + pad)
        let rw = roiX1 - roiX0
        let rh = roiY1 - roiY0
        if rw <= 0 || rh <= 0 { return }

        var roiData = [UInt8](repeating: 0, count: rw * rh * 4)
        for y in 0..<rh {
            let srcRow = (roiY0 + y) * bytesPerRow + roiX0 * 4
            let dstRow = y * rw * 4
            for x in 0..<rw {
                let sp = srcRow + x * 4
                let dp = dstRow + x * 4
                // BGRA -> RGBA
                roiData[dp] = ptr[sp + 2]
                roiData[dp + 1] = ptr[sp + 1]
                roiData[dp + 2] = ptr[sp]
                roiData[dp + 3] = ptr[sp + 3]
            }
        }

        var roiImage = RGBAImage(data: roiData, width: rw, height: rh)
        let localX = anchor.x - roiX0
        let localY = anchor.y - roiY0

        ImageWatermarkRemover.applyUnblend(&roiImage, mask: mask, posX: localX, posY: localY)
        applyVideoEdgeDerange(&roiImage, mask: mask, posX: localX, posY: localY)
        ImageWatermarkRemover.applyAdaptiveDenoise(&roiImage, mask: mask, posX: localX, posY: localY)

        for y in 0..<rh {
            let dstRow = (roiY0 + y) * bytesPerRow + roiX0 * 4
            let srcRow = y * rw * 4
            for x in 0..<rw {
                let sp = srcRow + x * 4
                let dp = dstRow + x * 4
                // RGBA -> BGRA
                ptr[dp] = roiImage.data[sp + 2]
                ptr[dp + 1] = roiImage.data[sp + 1]
                ptr[dp + 2] = roiImage.data[sp]
            }
        }
    }

    private static func applyVideoEdgeDerange(_ image: inout RGBAImage, mask: AlphaMask, posX: Int, posY: Int) {
        let W = image.width, H = image.height
        let mw = mask.width, mh = mask.height

        for j in 1..<(mh - 1) {
            for i in 1..<(mw - 1) {
                let idx = j * mw + i
                let al = mask.data[idx]
                if al < 0.04 { continue }

                let px = posX + i
                let py = posY + j
                if px <= 0 || px >= W - 1 || py <= 0 || py >= H - 1 { continue }

                let grad = abs(mask.data[idx + 1] - mask.data[idx - 1]) + abs(mask.data[(j + 1) * mw + i] - mask.data[(j - 1) * mw + i])
                let coreWeight: Float = al > 0.45 ? min(0.55, (al - 0.45) / 0.40 * 0.55) : 0
                let edgeWeight: Float = grad >= 0.08 ? min(0.45, grad * 4.5 * 0.45) : 0
                let totalBlend = max(edgeWeight, coreWeight)
                if totalBlend <= 0.01 { continue }

                let p = (py * W + px) * 4
                let t: Float = 1.0 - totalBlend
                let pL = (py * W + (px - 1)) * 4
                let pR = (py * W + (px + 1)) * 4
                let pU = ((py - 1) * W + px) * 4
                let pD = ((py + 1) * W + px) * 4

                for c in 0..<3 {
                    let avg = Float(Int(image.data[pL + c]) + Int(image.data[pR + c]) + Int(image.data[pU + c]) + Int(image.data[pD + c])) * 0.25
                    let v = Float(image.data[p + c]) * t + avg * totalBlend
                    image.data[p + c] = UInt8(max(0, min(255, Int(v.rounded()))))
                }
            }
        }
    }
}

private final class LockedAnchorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: VideoAnchor
    init(_ value: VideoAnchor) { self.value = value }
    func get() -> VideoAnchor { lock.withLock { value } }
    func set(_ newValue: VideoAnchor) { lock.withLock { value = newValue } }
}

private final class LockedErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Error?
    func get() -> Error? { lock.withLock { value } }
    func set(_ newValue: Error) { lock.withLock { if value == nil { value = newValue } } }
}

private final class LockedIntBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Int
    init(_ value: Int) { self.value = value }
    func get() -> Int { lock.withLock { value } }
    @discardableResult func increment() -> Int { lock.withLock { value += 1; return value } }
}

private struct SendableAVBox: @unchecked Sendable {
    let reader: AVAssetReader
    let audioReader: AVAssetReader?
    let writer: AVAssetWriter
    let videoOutput: AVAssetReaderTrackOutput
    let videoInput: AVAssetWriterInput
    let pixelAdaptor: AVAssetWriterInputPixelBufferAdaptor
    let audioOutput: AVAssetReaderTrackOutput?
    let audioInput: AVAssetWriterInput?
}
