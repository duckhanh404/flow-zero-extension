import XCTest
import AVFoundation
@testable import FlowZeroCore

final class FlowZeroCoreTests: XCTestCase {

    func testRealFlow512x382FixtureRemovesSmallStarCleanly() throws {
        guard let url = Bundle.module.url(forResource: "real-flow-512x382", withExtension: "rgba", subdirectory: "Fixtures") else {
            XCTFail("Missing fixture real-flow-512x382.rgba")
            return
        }
        let raw = try Data(contentsOf: url)
        let W = 512, H = 382
        XCTAssertEqual(raw.count, W * H * 4)

        let before = [UInt8](raw)
        var image = RGBAImage(data: before, width: W, height: H)
        let result = ImageWatermarkRemover.process(&image)

        XCTAssertTrue(result.applied, "Detection must fire on real 512x382 export")
        XCTAssertNil(result.reason)
        guard let pos = result.pos else {
            XCTFail("pos must be present")
            return
        }
        XCTAssertLessThanOrEqual(abs(pos.x - 459), 4)
        XCTAssertLessThanOrEqual(abs(pos.y - 329), 4)
        XCTAssertLessThanOrEqual(pos.width, 26)
        XCTAssertGreaterThan(result.touched, 0)

        let pad = 12
        for y in 0..<H {
            for x in 0..<W {
                let inside = x >= pos.x - pad && x <= pos.x + pos.width + pad &&
                             y >= pos.y - pad && y <= pos.y + pos.height + pad
                if !inside {
                    let p = (y * W + x) * 4
                    if image.data[p] != before[p] || image.data[p+1] != before[p+1] || image.data[p+2] != before[p+2] {
                        XCTFail("Pixel outside watermark region modified at (\(x), \(y))")
                        return
                    }
                }
            }
        }
    }

    func testStrictAnchorDetectsAndRemoves1024x1024Watermark() {
        let W = 1024, H = 1024
        let margin = 78
        let ax = W - 48 - margin
        let ay = H - 48 - margin
        var data = [UInt8](repeating: 0, count: W * H * 4)
        for i in stride(from: 0, to: data.count, by: 4) {
            data[i] = 100; data[i + 1] = 110; data[i + 2] = 120; data[i + 3] = 255
        }

        let mask = AlphaMask.base48
        for j in 0..<mask.height {
            for i in 0..<mask.width {
                let a = mask.data[j * mask.width + i]
                let p = ((ay + j) * W + (ax + i)) * 4
                for c in 0..<3 {
                    let v = Float(data[p + c]) * (1 - a) + 255.0 * a
                    data[p + c] = UInt8(max(0, min(255, Int(v.rounded()))))
                }
            }
        }

        var image = RGBAImage(data: data, width: W, height: H)
        let result = ImageWatermarkRemover.process(&image)

        XCTAssertTrue(result.applied)
        XCTAssertEqual(result.mode, "strict")
        XCTAssertEqual(result.pos?.x, ax)
        XCTAssertEqual(result.pos?.y, ay)
        XCTAssertGreaterThan(result.ncc, 0.9)
    }

    func testFlatBackgroundWithoutWatermarkIsRejected() {
        let W = 1024, H = 1024
        var data = [UInt8](repeating: 0, count: W * H * 4)
        for i in stride(from: 0, to: data.count, by: 4) {
            data[i] = 128; data[i + 1] = 128; data[i + 2] = 128; data[i + 3] = 255
        }
        var image = RGBAImage(data: data, width: W, height: H)
        let result = ImageWatermarkRemover.process(&image)

        XCTAssertFalse(result.applied)
        XCTAssertEqual(result.reason, "watermark_not_found")
    }

    func testMediaInspectorOutputURLAndFolderScanning() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("flowzero_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let subDir = tmpDir.appendingPathComponent("subfolder")
        try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)

        let img1 = tmpDir.appendingPathComponent("photo.png")
        let imgClean = tmpDir.appendingPathComponent("photo_clean.png")
        let vid1 = tmpDir.appendingPathComponent("clip.mp4")
        let txt1 = tmpDir.appendingPathComponent("notes.txt")
        let subImg = subDir.appendingPathComponent("nested.png")

        try Data().write(to: img1)
        try Data().write(to: imgClean)
        try Data().write(to: vid1)
        try Data().write(to: txt1)
        try Data().write(to: subImg)

        let scanned = try MediaInspector.scanFolder(tmpDir)
        let names = scanned.map { $0.lastPathComponent }
        XCTAssertEqual(names, ["clip.mp4", "photo.png"])
        XCTAssertEqual(MediaInspector.outputURL(for: img1).lastPathComponent, "photo_clean.png")
        XCTAssertEqual(MediaInspector.outputURL(for: vid1).lastPathComponent, "clip_clean.mp4")
    }

    func testAspectRatioAndVideoAnchors() {
        XCTAssertEqual(MediaInspector.formatAspectRatio(width: 1376, height: 768), "16:9")
        XCTAssertEqual(MediaInspector.formatAspectRatio(width: 768, height: 1376), "9:16")
        XCTAssertEqual(MediaInspector.formatAspectRatio(width: 1024, height: 1024), "1:1")
        XCTAssertEqual(MediaInspector.formatAspectRatio(width: 1200, height: 896), "4:3")

        let a720 = WatermarkProfiles.videoAnchor(width: 1280, height: 720)
        XCTAssertEqual(a720.width, 48)
        XCTAssertEqual(a720.x, 1280 - 48 - 96)

        let a1080 = WatermarkProfiles.videoAnchor(width: 1080, height: 1920)
        XCTAssertEqual(a1080.width, 72)
        XCTAssertEqual(a1080.x, 1080 - 72 - 144)
    }

    func testDetectOnlyDoesNotMutateImageAndFiltersCleanImage() throws {
        guard let url = Bundle.module.url(forResource: "real-flow-512x382", withExtension: "rgba", subdirectory: "Fixtures") else {
            XCTFail("Missing fixture real-flow-512x382.rgba")
            return
        }
        let raw = try Data(contentsOf: url)
        let image = RGBAImage(data: [UInt8](raw), width: 512, height: 382)
        let det = ImageWatermarkRemover.detect(image)
        XCTAssertTrue(det.applied)
        XCTAssertFalse(det.clean)
        XCTAssertEqual(det.touched, 0)
        XCTAssertNotNil(det.pos)

        // Clean flat image should return applied == false
        var cleanData = [UInt8](repeating: 0, count: 640 * 480 * 4)
        for i in stride(from: 0, to: cleanData.count, by: 4) {
            cleanData[i] = 90; cleanData[i + 1] = 100; cleanData[i + 2] = 110; cleanData[i + 3] = 255
        }
        let cleanImage = RGBAImage(data: cleanData, width: 640, height: 480)
        let cleanDet = ImageWatermarkRemover.detect(cleanImage)
        XCTAssertFalse(cleanDet.applied)
    }

    func testVideoFrameWatermarkDetection() {
        let W = 1280, H = 720
        var cleanData = [UInt8](repeating: 0, count: W * H * 4)
        for i in stride(from: 0, to: cleanData.count, by: 4) {
            cleanData[i] = 70; cleanData[i + 1] = 85; cleanData[i + 2] = 95; cleanData[i + 3] = 255
        }
        let cleanFrame = RGBAImage(data: cleanData, width: W, height: H)
        XCTAssertFalse(VideoWatermarkRemover.detectWatermark(in: cleanFrame))

        // Blend 48x48 watermark at videoAnchor
        var markedData = cleanData
        let anchor = WatermarkProfiles.videoAnchor(width: W, height: H)
        let mask = AlphaMask.base48
        for j in 0..<mask.height {
            for i in 0..<mask.width {
                let a = mask.data[j * mask.width + i]
                let p = ((anchor.y + j) * W + (anchor.x + i)) * 4
                for c in 0..<3 {
                    let v = Float(markedData[p + c]) * (1 - a) + 255.0 * a
                    markedData[p + c] = UInt8(max(0, min(255, Int(v.rounded()))))
                }
            }
        }
        let markedFrame = RGBAImage(data: markedData, width: W, height: H)
        XCTAssertTrue(VideoWatermarkRemover.detectWatermark(in: markedFrame))
    }

    func testVideoProcessingPreservesAudioTrack() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("flowzero_av_test_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let inputURL = tmpDir.appendingPathComponent("sample.mp4")
        try await createSampleVideoWithAudio(at: inputURL, width: 1280, height: 720, durationSeconds: 1.0)

        let result = try await VideoWatermarkRemover.processFile(at: inputURL)
        XCTAssertTrue(result.applied)
        XCTAssertGreaterThan(result.framesProcessed, 0)
        XCTAssertEqual(result.outputURL.lastPathComponent, "sample_clean.mp4")

        let outAsset = AVURLAsset(url: result.outputURL)
        let audioTracks = try await outAsset.loadTracks(withMediaType: .audio)
        XCTAssertFalse(audioTracks.isEmpty, "Processed video must retain its audio track")

        let outDuration = try await outAsset.load(.duration).seconds
        XCTAssertGreaterThan(outDuration, 0.5)

        // Verify decoded audio samples are non-silent
        let reader = try AVAssetReader(asset: outAsset)
        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let trackOut = AVAssetReaderTrackOutput(track: audioTracks[0], outputSettings: pcmSettings)
        XCTAssertTrue(reader.canAdd(trackOut))
        reader.add(trackOut)
        XCTAssertTrue(reader.startReading())

        var peakAmplitude: Float = 0
        while let sample = trackOut.copyNextSampleBuffer(),
              let block = CMSampleBufferGetDataBuffer(sample) {
            let len = CMBlockBufferGetDataLength(block)
            var bytes = [Int16](repeating: 0, count: len / 2)
            bytes.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: len, destination: base)
                }
            }
            for s in bytes {
                let norm = abs(Float(s)) / Float(Int16.max)
                if norm > peakAmplitude { peakAmplitude = norm }
            }
        }
        XCTAssertGreaterThan(peakAmplitude, 0.05, "Audio track in processed video must not be silent")
    }

    private func createSampleVideoWithAudio(at url: URL, width: Int, height: Int, durationSeconds: Double) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height
        ]
        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height
            ]
        )
        writer.add(vInput)

        let sampleRate = 48_000.0
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 128_000
        ]
        let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        aInput.expectsMediaDataInRealTime = false
        writer.add(aInput)

        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let fps = 24
        let totalFrames = Int(durationSeconds * Double(fps))
        let anchor = WatermarkProfiles.videoAnchor(width: width, height: height)
        let mask = AlphaMask.base48

        for f in 0..<totalFrames {
            while !vInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let pixelBuffer = pb else { continue }
            CVPixelBufferLockBaseAddress(pixelBuffer, [])
            if let base = CVPixelBufferGetBaseAddress(pixelBuffer) {
                let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
                let ptr = base.assumingMemoryBound(to: UInt8.self)
                for y in 0..<height {
                    let row = y * bytesPerRow
                    for x in 0..<width {
                        let p = row + x * 4
                        ptr[p] = 80; ptr[p + 1] = 80; ptr[p + 2] = 80; ptr[p + 3] = 255
                    }
                }
                for j in 0..<mask.height {
                    for i in 0..<mask.width {
                        let a = mask.data[j * mask.width + i]
                        let p = (anchor.y + j) * bytesPerRow + (anchor.x + i) * 4
                        for c in 0..<3 {
                            let v = Float(ptr[p + c]) * (1 - a) + 255.0 * a
                            ptr[p + c] = UInt8(max(0, min(255, Int(v.rounded()))))
                        }
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
            adaptor.append(pixelBuffer, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: CMTimeScale(fps)))
        }
        vInput.markAsFinished()

        // Append 1 second of 440Hz sine wave audio
        let totalSamples = Int(sampleRate * durationSeconds)
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &formatDesc)

        let chunkSize = 1024
        var sampleIndex = 0
        while sampleIndex < totalSamples {
            while !aInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            let count = min(chunkSize, totalSamples - sampleIndex)
            var pcm = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                let t = Double(sampleIndex + i) / sampleRate
                pcm[i] = Int16(sin(2.0 * .pi * 440.0 * t) * 16000.0)
            }
            let dataSize = count * 2
            var blockBuf: CMBlockBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: dataSize, blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: dataSize, flags: 0, blockBufferOut: &blockBuf)
            if let bb = blockBuf {
                pcm.withUnsafeBytes { rawPtr in
                    if let base = rawPtr.baseAddress {
                        CMBlockBufferReplaceDataBytes(with: base, blockBuffer: bb, offsetIntoDestination: 0, dataLength: dataSize)
                    }
                }
                var sbuf: CMSampleBuffer?
                let pts = CMTime(value: CMTimeValue(sampleIndex), timescale: CMTimeScale(sampleRate))
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: bb, formatDescription: formatDesc!, sampleCount: count, presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sbuf)
                if let sb = sbuf {
                    aInput.append(sb)
                }
            }
            sampleIndex += count
        }
        aInput.markAsFinished()

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            writer.finishWriting { cont.resume() }
        }
    }
}
