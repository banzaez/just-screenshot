import Foundation
import AppKit
import AVFoundation
import CoreGraphics
import CoreImage
import CoreVideo
@testable import JustScreenshotApp

func makeSolidNSImage(size: NSSize, color: NSColor, scale: CGFloat = 1.0) -> NSImage {
    let pixelW = max(1, Int((size.width * scale).rounded()))
    let pixelH = max(1, Int((size.height * scale).rounded()))
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: pixelW,
        height: pixelH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(color.usingColorSpace(.sRGB)?.cgColor ?? color.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: pixelW, height: pixelH))
    let cg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cg)
    rep.size = size
    let img = NSImage(size: size)
    img.addRepresentation(rep)
    return img
}

func makeTextNSImage(text: String, pointSize: NSSize, scale: CGFloat) -> NSImage {
    let pixelW = max(1, Int((pointSize.width * scale).rounded()))
    let pixelH = max(1, Int((pointSize.height * scale).rounded()))
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: pixelW,
        height: pixelH,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.scaleBy(x: scale, y: scale)
    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    NSColor.white.setFill()
    NSRect(origin: .zero, size: pointSize).fill()
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 22, weight: .semibold),
        .foregroundColor: NSColor.black
    ]
    (text as NSString).draw(at: NSPoint(x: 20, y: pointSize.height * 0.38), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()

    let cg = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cg)
    rep.size = pointSize
    let img = NSImage(size: pointSize)
    img.addRepresentation(rep)
    return img
}

/// Создает синтетический MP4-файл с левой красной и правой синей половинами для проверки crop/blur/smartZoom
func writeSyntheticMP4(
    to url: URL,
    width: Int = 160,
    height: Int = 120,
    fps: Int = 15,
    durationSeconds: Double = 1.0,
    simulateStopFailure: Bool = false
) async throws {
    if FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
    }

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height
    ]
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    input.expectsMediaDataInRealTime = false

    let attrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: input,
        sourcePixelBufferAttributes: attrs
    )

    writer.add(input)
    guard writer.startWriting() else {
        throw writer.error ?? VideoExportError.exportFailed("Synthetic writer startWriting failed")
    }
    writer.startSession(atSourceTime: .zero)

    let totalFrames = max(2, Int((durationSeconds * Double(fps)).rounded()))
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    for frameIdx in 0..<totalFrames {
        while !input.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        var pixelBufferOut: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBufferOut
        )
        guard status == kCVReturnSuccess, let pb = pixelBufferOut else {
            throw VideoExportError.exportFailed("Failed to allocate pixel buffer")
        }

        CVPixelBufferLockBaseAddress(pb, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pb),
           let ctx = CGContext(
               data: baseAddress,
               width: width,
               height: height,
               bitsPerComponent: 8,
               bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
               space: colorSpace,
               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
           ) {
            ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])

        let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
        adaptor.append(pb, withPresentationTime: pts)
    }

    if simulateStopFailure {
        let session = ScreenRecorderService.RecordingSession(writer: writer, url: url, frameCount: totalFrames)
        _ = try await session.finish { throw CocoaError(.fileReadUnknown) }
        return
    }
    input.markAsFinished()
    nonisolated(unsafe) let finishingWriter = writer
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        finishingWriter.finishWriting {
            if finishingWriter.status == .completed {
                cont.resume()
            } else {
                cont.resume(throwing: finishingWriter.error ?? VideoExportError.exportFailed("Synthetic writer finish failed"))
            }
        }
    }
}

/// Создает синтетический MP4 с 1 видеодорожкой и 2 AAC-аудиодорожками (тишина + синус 440 Гц)
func writeSyntheticMP4WithDualAudio(
    to url: URL,
    durationSeconds: Double = 0.6
) async throws {
    if FileManager.default.fileExists(atPath: url.path) {
        try FileManager.default.removeItem(at: url)
    }

    let width = 160
    let height = 120
    let fps = 15
    let sampleRate = 48_000.0
    let channels = 2

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoSettings: [String: Any] = [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width,
        AVVideoHeightKey: height
    ]
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    videoInput.expectsMediaDataInRealTime = false

    let attrs: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
        kCVPixelBufferWidthKey as String: width,
        kCVPixelBufferHeightKey as String: height
    ]
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(
        assetWriterInput: videoInput,
        sourcePixelBufferAttributes: attrs
    )

    let aacSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: Int(sampleRate),
        AVNumberOfChannelsKey: channels,
        AVEncoderBitRateKey: 128_000
    ]
    let audioInput1 = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
    audioInput1.expectsMediaDataInRealTime = false
    let audioInput2 = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
    audioInput2.expectsMediaDataInRealTime = false

    writer.add(videoInput)
    writer.add(audioInput1)
    writer.add(audioInput2)

    guard writer.startWriting() else {
        throw writer.error ?? VideoExportError.exportFailed("Dual audio writer startWriting failed")
    }
    writer.startSession(atSourceTime: .zero)

    let totalFrames = max(2, Int((durationSeconds * Double(fps)).rounded()))
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    for frameIdx in 0..<totalFrames {
        while !videoInput.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        var pixelBufferOut: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &pixelBufferOut
        )
        guard status == kCVReturnSuccess, let pb = pixelBufferOut else {
            throw VideoExportError.exportFailed("Failed to allocate pixel buffer")
        }
        CVPixelBufferLockBaseAddress(pb, [])
        if let baseAddress = CVPixelBufferGetBaseAddress(pb),
           let ctx = CGContext(
               data: baseAddress,
               width: width,
               height: height,
               bitsPerComponent: 8,
               bytesPerRow: CVPixelBufferGetBytesPerRow(pb),
               space: colorSpace,
               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
           ) {
            ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.8, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        let pts = CMTime(value: CMTimeValue(frameIdx), timescale: CMTimeScale(fps))
        adaptor.append(pb, withPresentationTime: pts)
    }
    videoInput.markAsFinished()

    func makePCMSampleBuffer(sampleOffset: Int, frameCount: Int, frequencyHz: Double, amplitude: Float) throws -> CMSampleBuffer {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: UInt32(channels * MemoryLayout<Float>.size),
            mFramesPerPacket: 1,
            mBytesPerFrame: UInt32(channels * MemoryLayout<Float>.size),
            mChannelsPerFrame: UInt32(channels),
            mBitsPerChannel: 32,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        let fmtStatus = CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        guard fmtStatus == noErr, let formatDesc else {
            throw VideoExportError.exportFailed("Failed to create audio format description")
        }

        let totalSamples = frameCount * channels
        var samples = [Float](repeating: 0, count: totalSamples)
        if amplitude > 0 {
            for i in 0..<frameCount {
                let t = Double(sampleOffset + i) / sampleRate
                let val = amplitude * Float(sin(2.0 * Double.pi * frequencyHz * t))
                samples[i * channels] = val
                samples[i * channels + 1] = val
            }
        }

        let byteCount = totalSamples * MemoryLayout<Float>.size
        var blockBuffer: CMBlockBuffer?
        let bbStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard bbStatus == kCMBlockBufferNoErr, let blockBuffer else {
            throw VideoExportError.exportFailed("Failed to create CMBlockBuffer")
        }

        try samples.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            let replaceStatus = CMBlockBufferReplaceDataBytes(
                with: base,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
            if replaceStatus != kCMBlockBufferNoErr {
                throw VideoExportError.exportFailed("Failed to copy PCM bytes")
            }
        }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: CMTimeValue(sampleOffset), timescale: CMTimeScale(sampleRate))
        let sbStatus = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            presentationTimeStamp: pts,
            packetDescriptions: nil,
            sampleBufferOut: &sampleBuffer
        )
        guard sbStatus == noErr, let sampleBuffer else {
            throw VideoExportError.exportFailed("Failed to create audio CMSampleBuffer")
        }
        return sampleBuffer
    }

    let totalAudioSamples = Int((durationSeconds * sampleRate).rounded())
    let chunkSize = 1024
    var offset = 0
    while offset < totalAudioSamples {
        let count = min(chunkSize, totalAudioSamples - offset)
        while !audioInput1.isReadyForMoreMediaData || !audioInput2.isReadyForMoreMediaData {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        let sb1 = try makePCMSampleBuffer(sampleOffset: offset, frameCount: count, frequencyHz: 0, amplitude: 0)
        let sb2 = try makePCMSampleBuffer(sampleOffset: offset, frameCount: count, frequencyHz: 440, amplitude: 0.5)
        audioInput1.append(sb1)
        audioInput2.append(sb2)
        offset += count
    }

    audioInput1.markAsFinished()
    audioInput2.markAsFinished()

    nonisolated(unsafe) let finishingWriter = writer
    try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
        finishingWriter.finishWriting {
            if finishingWriter.status == .completed {
                cont.resume()
            } else {
                cont.resume(throwing: finishingWriter.error ?? VideoExportError.exportFailed("Dual audio writer finish failed"))
            }
        }
    }
}

func extractFormatSpecifiers(from template: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:l|ll)?(?:\\.[0-9]+)?[@dDuUxXfFgGs]")
    let ns = template as NSString
    return regex.matches(in: template, range: NSRange(location: 0, length: ns.length)).map {
        ns.substring(with: $0.range)
    }
}
