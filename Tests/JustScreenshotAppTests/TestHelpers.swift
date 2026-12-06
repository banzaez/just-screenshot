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
    durationSeconds: Double = 1.0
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

func extractFormatSpecifiers(from template: String) -> [String] {
    let regex = try! NSRegularExpression(pattern: "%(?:\\d+\\$)?(?:l|ll)?(?:\\.[0-9]+)?[@dDuUxXfFgGs]")
    let ns = template as NSString
    return regex.matches(in: template, range: NSRange(location: 0, length: ns.length)).map {
        ns.substring(with: $0.range)
    }
}
