import Testing
import Foundation
import AVFoundation
import CoreGraphics
import ImageIO
@testable import JustScreenshotApp

@Suite("End-to-End Video & Animated Export Tests")
struct VideoAndAnimatedExportTests {

    @Test @MainActor func testMP4ExportWithCropBlurAndSmartZoom() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VideoExportE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("src.mp4")
        let destURL = tempDir.appendingPathComponent("out.mp4")
        try await writeSyntheticMP4(to: sourceURL, width: 160, height: 120, fps: 15, durationSeconds: 1.0)

        let blurAnno = VideoAnnotationItem(
            type: .blur,
            rect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        )
        let options = VideoExportOptions(
            trimStart: 0.0,
            trimEnd: 1.0,
            playbackRate: 1.0,
            cropRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            gifFPS: 15,
            annotations: [blurAnno],
            smartZoom: true,
            smartZoomScale: .subtle
        )

        try await VideoExportService.shared.exportVideo(
            sourceURL: sourceURL,
            destinationURL: destURL,
            options: options,
            progressHandler: { _ in }
        )

        let outAsset = AVURLAsset(url: destURL)
        let outTrack = try #require(try await outAsset.loadTracks(withMediaType: .video).first)
        let outNaturalSize = try await outTrack.load(.naturalSize)
        #expect(Int(outNaturalSize.width.rounded()) == 80)
        #expect(Int(outNaturalSize.height.rounded()) == 60)

        let generator = AVAssetImageGenerator(asset: outAsset)
        generator.appliesPreferredTrackTransform = true
        let frameCG = try await generator.image(at: .zero).image
        let sampler = ScreenPixelSampler(image: frameCG)
        let centerHex = sampler.getPixelHex(
            at: CGPoint(x: Double(frameCG.width) / 2.0, y: Double(frameCG.height) / 2.0),
            viewBounds: CGRect(x: 0, y: 0, width: frameCG.width, height: frameCG.height)
        )
        #expect(centerHex != "#FF0000" && centerHex != "#0000FF")
    }

    @Test func testMP4ExportShortClipAndInPlaceOverwrite() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VideoShortOverwrite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let clipURL = tempDir.appendingPathComponent("short.mp4")
        try await writeSyntheticMP4(to: clipURL, width: 160, height: 120, fps: 15, durationSeconds: 0.35)

        let options = VideoExportOptions(
            playbackRate: 1.0,
            cropRect: CGRect(x: 0.0, y: 0.0, width: 0.5, height: 0.5),
            smartZoom: true
        )

        try await VideoExportService.shared.exportVideo(
            sourceURL: clipURL,
            destinationURL: clipURL,
            options: options,
            progressHandler: { _ in }
        )

        let outAsset = AVURLAsset(url: clipURL)
        let outTrack = try #require(try await outAsset.loadTracks(withMediaType: .video).first)
        let size = try await outTrack.load(.naturalSize)
        #expect(Int(size.width.rounded()) == 80)
        #expect(Int(size.height.rounded()) == 60)
    }

    @Test func testGIFAndWebPExportEndToEnd() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("AnimatedExportE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("src.mp4")
        let gifURL = tempDir.appendingPathComponent("out.gif")
        let webpURL = tempDir.appendingPathComponent("out.webp")
        try await writeSyntheticMP4(to: sourceURL, width: 160, height: 120, fps: 15, durationSeconds: 0.8)

        let options = VideoExportOptions(
            trimStart: 0.0,
            trimEnd: 0.8,
            playbackRate: 1.5,
            cropRect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
            gifFPS: 10
        )

        try await VideoExportService.shared.exportGIF(
            sourceURL: sourceURL,
            destinationURL: gifURL,
            options: options,
            progressHandler: { _ in }
        )

        let gifSource = try #require(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
        let frameCount = CGImageSourceGetCount(gifSource)
        #expect(frameCount >= 2)
        let firstGifFrame = try #require(CGImageSourceCreateImageAtIndex(gifSource, 0, nil))
        #expect(firstGifFrame.width == 80)
        #expect(firstGifFrame.height == 60)

        try await VideoExportService.shared.exportWebP(
            sourceURL: sourceURL,
            destinationURL: webpURL,
            options: options,
            progressHandler: { _ in }
        )

        let webpData = try Data(contentsOf: webpURL)
        #expect(webpData.count > 20)
        #expect(String(data: webpData.prefix(4), encoding: .ascii) == "RIFF")
        #expect(String(data: webpData.subdata(in: 8..<12), encoding: .ascii) == "WEBP")
    }

    @Test @MainActor func testRecordingPhaseAndRecorderIdleCancel() async throws {
        let manager = AppWindowManager.shared
        #expect(manager.recordingPhase == .idle)
        #expect(!manager.isRecording)
        #expect(!manager.isRecordingPreparing)

        // Отмена в состоянии idle не должна приводить к ошибкам
        await ScreenRecorderService.shared.cancelRecording()
        let stopped = try await ScreenRecorderService.shared.stopRecording()
        #expect(stopped == nil)
    }

    @Test func testMP4ExportPreservesSecondAudioTrack() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("DualAudioExport-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("dual_audio_src.mp4")
        let destURL = tempDir.appendingPathComponent("dual_audio_out.mp4")
        try await writeSyntheticMP4WithDualAudio(to: sourceURL, durationSeconds: 0.6)

        let options = VideoExportOptions(
            trimStart: 0.0,
            trimEnd: 0.6,
            playbackRate: 1.0
        )

        try await VideoExportService.shared.exportVideo(
            sourceURL: sourceURL,
            destinationURL: destURL,
            options: options,
            progressHandler: { _ in }
        )

        let outAsset = AVURLAsset(url: destURL)
        let outAudioTracks = try await outAsset.loadTracks(withMediaType: .audio)
        #expect(!outAudioTracks.isEmpty)

        let reader = try AVAssetReader(asset: outAsset)
        let pcmSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        var outputs: [AVAssetReaderTrackOutput] = []
        for track in outAudioTracks {
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: pcmSettings)
            if reader.canAdd(output) {
                reader.add(output)
                outputs.append(output)
            }
        }
        #expect(reader.startReading())

        var peakAmplitude: Float = 0.0
        for output in outputs {
            while let sampleBuffer = output.copyNextSampleBuffer() {
                if let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) {
                    var lengthAtOffset = 0
                    var totalLength = 0
                    var dataPointer: UnsafeMutablePointer<Int8>?
                    let status = CMBlockBufferGetDataPointer(
                        blockBuffer,
                        atOffset: 0,
                        lengthAtOffsetOut: &lengthAtOffset,
                        totalLengthOut: &totalLength,
                        dataPointerOut: &dataPointer
                    )
                    if status == noErr, let ptr = dataPointer {
                        let floatCount = totalLength / MemoryLayout<Float>.size
                        ptr.withMemoryRebound(to: Float.self, capacity: floatCount) { floatPtr in
                            for i in 0..<floatCount {
                                let absVal = abs(floatPtr[i])
                                if absVal > peakAmplitude {
                                    peakAmplitude = absVal
                                }
                            }
                        }
                    }
                }
            }
        }

        #expect(peakAmplitude > 0.05)
    }

    @Test func testMP4ExportAppliesPlaybackRate() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("PlaybackRateE2E-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sourceURL = tempDir.appendingPathComponent("src.mp4")
        try await writeSyntheticMP4(to: sourceURL, width: 160, height: 120, fps: 15, durationSeconds: 2.0)

        for rate: Float in [0.5, 2.0, 4.0, 8.0] {
            let destURL = tempDir.appendingPathComponent("out_\(rate).mp4")
            let options = VideoExportOptions(
                trimStart: 0.0,
                trimEnd: 2.0,
                playbackRate: rate
            )
            try await VideoExportService.shared.exportVideo(
                sourceURL: sourceURL,
                destinationURL: destURL,
                options: options,
                progressHandler: { _ in }
            )
            let outAsset = AVURLAsset(url: destURL)
            let outDuration = try await outAsset.load(.duration).seconds
            let outTrack = try #require(try await outAsset.loadTracks(withMediaType: .video).first)
            let outFPS = try await outTrack.load(.nominalFrameRate)
            let expected = 2.0 / Double(rate)
            #expect(abs(outDuration - expected) < 0.15, "rate=\(rate): got \(outDuration)s, expected ~\(expected)s")
            #expect(outFPS <= 61.0, "rate=\(rate): fps=\(outFPS) should be resampled to <= 60 fps")
        }

        // Также проверяем ветку с videoComposition (smartZoom + crop) и GIF
        for rate: Float in [0.5, 2.0, 4.0, 8.0] {
            let compURL = tempDir.appendingPathComponent("comp_\(rate).mp4")
            let compOpts = VideoExportOptions(
                trimStart: 0.0,
                trimEnd: 2.0,
                playbackRate: rate,
                cropRect: CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8),
                smartZoom: true,
                smartZoomScale: .subtle
            )
            try await VideoExportService.shared.exportVideo(
                sourceURL: sourceURL,
                destinationURL: compURL,
                options: compOpts,
                progressHandler: { _ in }
            )
            let compDur = try await AVURLAsset(url: compURL).load(.duration).seconds
            let expected = 2.0 / Double(rate)
            #expect(abs(compDur - expected) < 0.15, "comp rate=\(rate): got \(compDur)s, expected ~\(expected)s")

            let gifURL = tempDir.appendingPathComponent("out_\(rate).gif")
            let gifOpts = VideoExportOptions(
                trimStart: 0.0,
                trimEnd: 2.0,
                playbackRate: rate,
                gifFPS: 15
            )
            try await VideoExportService.shared.exportGIF(
                sourceURL: sourceURL,
                destinationURL: gifURL,
                options: gifOpts,
                progressHandler: { _ in }
            )
            let gifSource = try #require(CGImageSourceCreateWithURL(gifURL as CFURL, nil))
            let frames = CGImageSourceGetCount(gifSource)
            let expectedFrames = max(1, Int(ceil((2.0 / Double(rate)) * 15.0)))
            let totalDuration = (0..<frames).reduce(0.0) { sum, idx in
                let props = CGImageSourceCopyPropertiesAtIndex(gifSource, idx, nil) as? [CFString: Any]
                let gifProps = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = (gifProps?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                    ?? (gifProps?[kCGImagePropertyGIFDelayTime] as? Double)
                    ?? 0
                return sum + delay
            }
            #expect(frames >= 1 && frames <= expectedFrames, "gif rate=\(rate): got \(frames) frames, expected <= \(expectedFrames)")
            #expect(abs(totalDuration - expected) < 0.2, "gif rate=\(rate): duration \(totalDuration)s, expected ~\(expected)s")
        }

        // Проверяем с двумя аудиодорожками и таймлапс-скоростью rate=8.0
        let audioSrcURL = tempDir.appendingPathComponent("src_audio.mp4")
        let audioOutURL = tempDir.appendingPathComponent("out_audio_8x.mp4")
        try await writeSyntheticMP4WithDualAudio(to: audioSrcURL, durationSeconds: 0.6)
        try await VideoExportService.shared.exportVideo(
            sourceURL: audioSrcURL,
            destinationURL: audioOutURL,
            options: VideoExportOptions(trimStart: 0, trimEnd: 0.6, playbackRate: 8.0),
            progressHandler: { _ in }
        )
        let audioAsset = AVURLAsset(url: audioOutURL)
        let audioOutDur = try await audioAsset.load(.duration).seconds
        #expect(abs(audioOutDur - (0.6 / 8.0)) < 0.15)

        // Проверяем явный outputFPS в пост-обработке (15fps → 10fps)
        let fpsOutURL = tempDir.appendingPathComponent("out_10fps.mp4")
        try await VideoExportService.shared.exportVideo(
            sourceURL: sourceURL,
            destinationURL: fpsOutURL,
            options: VideoExportOptions(trimStart: 0, trimEnd: 2.0, playbackRate: 1.0, outputFPS: 10),
            progressHandler: { _ in }
        )
        let fpsTrack = try #require(try await AVURLAsset(url: fpsOutURL).loadTracks(withMediaType: .video).first)
        let actualFPS = try await fpsTrack.load(.nominalFrameRate)
        #expect(actualFPS <= 11.5, "outputFPS=10: got \(actualFPS) fps")
    }
}

extension VideoAndAnimatedExportTests {
    @Test func failedCaptureStopPreservesPlayableFrames() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeSyntheticMP4(to: url, simulateStopFailure: true)
        let asset = AVURLAsset(url: url)
        let duration = try await asset.load(.duration)
        #expect(duration.seconds > 0.8)
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero)
        #expect(frame.image.width == 160)
    }

    @Test func requestedBlurCannotSilentlyDisappear() throws {
        let blur = BurnInAnnotation(kind: .blur, rect: CGRect(x: 0, y: 0, width: 1, height: 1), rotationAngle: 0)
        #expect(throws: VideoExportError.self) {
            try VideoAnnotationBurnIn.makeBlurMask(annotations: [blur], frameSize: .zero)
        }
        #expect(try VideoAnnotationBurnIn.makeBlurMask(annotations: [], frameSize: .zero) == nil)
    }
}

extension VideoAndAnimatedExportTests {
    @Test func writerFailureIsReportedWithoutAnotherFrame() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let writer = try AVAssetWriter(outputURL: dir.appendingPathComponent("video.mp4"), fileType: .mp4)
        writer.add(AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120
        ]))
        try FileManager.default.removeItem(at: dir)
        let id = ObjectIdentifier(writer)
        try await confirmation("Writer failure") { reported in
            let observation = ScreenRecorderService.observeFailure(of: writer) { failedID in
                #expect(failedID == id)
                reported()
            }
            defer { observation.invalidate() }
            try #require(!writer.startWriting())
            #expect(writer.status == .failed)
        }
    }

    @Test @MainActor func videoEditorExportOptionsPreservesNaturalFPSByDefault() {
        let model = VideoEditorModel(videoURL: URL(fileURLWithPath: "/tmp/nonexistent-test-video.mp4"))
        defer { model.cleanup() }
        #expect(model.currentExportOptions().outputFPS == nil)
    }

    @Test @MainActor func videoEditorBeginEditGestureRecordsUndoForCropAndAnnotations() {
        let model = VideoEditorModel(videoURL: URL(fileURLWithPath: "/tmp/nonexistent-test-video.mp4"))
        defer { model.cleanup() }

        let initialCrop = model.cropRect
        model.beginEditGesture()
        model.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.6, height: 0.6)
        #expect(model.canUndo)
        model.undo()
        #expect(model.cropRect == initialCrop)

        model.addAnnotation(type: .blur)
        let annoID = model.annotations[0].id
        let originalRect = model.annotations[0].rect
        model.beginEditGesture()
        var moved = model.annotations[0]
        moved.rect.origin = CGPoint(x: 0.05, y: 0.05)
        model.updateAnnotation(moved)
        model.undo()
        #expect(model.annotations.first(where: { $0.id == annoID })?.rect == originalRect)
    }
}
