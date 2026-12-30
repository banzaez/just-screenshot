import Foundation
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText

extension VideoAnnotationBurnIn {
    private final class CachedKeystrokeBadge: @unchecked Sendable {
        let image: CGImage
        let badgeSize: CGSize
        init(image: CGImage, badgeSize: CGSize) {
            self.image = image
            self.badgeSize = badgeSize
        }
    }

    // NSCache потокобезопасен; кэшируем thread-safe CGImage бейджей клавиш (alpha = 1.0) и их размер
    nonisolated(unsafe) private static let keystrokeBadgeCache: NSCache<NSString, CachedKeystrokeBadge> = {
        let c = NSCache<NSString, CachedKeystrokeBadge>()
        c.countLimit = 48
        return c
    }()
    nonisolated private static func makeOverlayContext(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0 else { return nil }
        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: srgbColorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    nonisolated static func applyKeystrokeOverlay(
        to image: CIImage,
        text: String,
        alpha: CGFloat,
        position: KeystrokePosition,
        size: KeystrokeSize
    ) -> CIImage {
        let extent = image.extent
        let width = extent.width
        let height = extent.height
        guard width > 24, height > 24 else { return image }

        let clampedAlpha = min(1.0, max(0.0, alpha))
        guard clampedAlpha > 0.001 else { return image }

        let baseScale = max(0.75, min(2.5, height / 720.0))
        let uiScale = baseScale * CGFloat(size.rawValue)
        let shadowPad = ceil(18.0 * uiScale)
        let edgeMargin = max(12.0, 24.0 * baseScale)
        let cacheKey = "\(text)|\(Int(width.rounded()))x\(Int(height.rounded()))|\(String(format: "%.3f", uiScale))" as NSString

        let badgeWidth: CGFloat
        let badgeHeight: CGFloat
        let cgOverlay: CGImage
        if let cached = keystrokeBadgeCache.object(forKey: cacheKey) {
            cgOverlay = cached.image
            badgeWidth = cached.badgeSize.width
            badgeHeight = cached.badgeSize.height
        } else {
            let fontSize = 18.0 * uiScale
            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, fontSize, nil)
            let textColor = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1.0)
            let attrs: [CFString: Any] = [
                kCTFontAttributeName: font,
                kCTForegroundColorAttributeName: textColor
            ]
            guard let attrString = CFAttributedStringCreate(nil, text as CFString, attrs as CFDictionary) else {
                return image
            }
            let line = CTLineCreateWithAttributedString(attrString)
            var ascent: CGFloat = 0
            var descent: CGFloat = 0
            let textWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            let textHeight = ascent + descent

            let hPad = 20.0 * uiScale
            let vPad = 12.0 * uiScale
            badgeWidth = min(max(24.0, width - 16.0), textWidth + hPad * 2)
            badgeHeight = min(max(20.0, height - 16.0), textHeight + vPad * 2)

            let overlayW = max(1, Int((badgeWidth + shadowPad * 2).rounded(.up)))
            let overlayH = max(1, Int((badgeHeight + shadowPad * 2).rounded(.up)))
            guard let ctx = makeOverlayContext(width: overlayW, height: overlayH) else {
                return image
            }

            let localBadgeRect = CGRect(x: shadowPad, y: shadowPad, width: badgeWidth, height: badgeHeight)
            let cornerRadius = min(10.0 * uiScale, min(badgeWidth, badgeHeight) / 2.0)
            let path = CGPath(roundedRect: localBadgeRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -3 * uiScale), blur: 12 * uiScale, color: CGColor(gray: 0, alpha: 0.65))
            ctx.setFillColor(CGColor(srgbRed: 0.07, green: 0.07, blue: 0.09, alpha: 0.94))
            ctx.addPath(path)
            ctx.fillPath()

            ctx.setStrokeColor(CGColor(gray: 1.0, alpha: 0.35))
            ctx.setLineWidth(1.5 * uiScale)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()

            let textX = localBadgeRect.origin.x + max(4.0, (badgeWidth - textWidth) / 2.0)
            let textY = localBadgeRect.origin.y + (badgeHeight - textHeight) / 2.0 + descent
            ctx.textPosition = CGPoint(x: textX, y: textY)
            CTLineDraw(line, ctx)

            guard let rendered = ctx.makeImage() else { return image }
            keystrokeBadgeCache.setObject(
                CachedKeystrokeBadge(image: rendered, badgeSize: CGSize(width: badgeWidth, height: badgeHeight)),
                forKey: cacheKey
            )
            cgOverlay = rendered
        }

        let badgeX: CGFloat
        let badgeY: CGFloat
        switch position {
        case .bottomCenter:
            badgeX = max(8.0, (width - badgeWidth) / 2.0)
            badgeY = min(height - badgeHeight - 8.0, edgeMargin + 12.0)
        case .bottomLeft:
            badgeX = min(max(8.0, edgeMargin), max(8.0, width - badgeWidth - 8.0))
            badgeY = min(height - badgeHeight - 8.0, edgeMargin + 12.0)
        case .bottomRight:
            badgeX = max(8.0, width - badgeWidth - edgeMargin)
            badgeY = min(height - badgeHeight - 8.0, edgeMargin + 12.0)
        case .topCenter:
            badgeX = max(8.0, (width - badgeWidth) / 2.0)
            badgeY = max(8.0, height - badgeHeight - edgeMargin - 12.0)
        }

        var overlayCI = CIImage(cgImage: cgOverlay)
            .transformed(by: CGAffineTransform(translationX: badgeX - shadowPad, y: badgeY - shadowPad))
        if clampedAlpha < 0.999 {
            let matrix = CIFilter.colorMatrix()
            matrix.inputImage = overlayCI
            matrix.aVector = CIVector(x: 0, y: 0, z: 0, w: clampedAlpha)
            if let faded = matrix.outputImage {
                overlayCI = faded
            }
        }
        return overlayCI.composited(over: image).cropped(to: extent)
    }

    nonisolated static func applyClickRipples(
        to image: CIImage,
        ripples: [ActiveClickRipple]
    ) -> CIImage {
        let extent = image.extent
        let width = extent.width
        let height = extent.height
        guard width > 16, height > 16 else { return image }

        let uiScale = max(0.75, min(2.5, height / 720.0))
        let strokeWidth = 2.2 * uiScale
        var unionRect = CGRect.null
        var drawItems: [(rect: CGRect, alpha: CGFloat, isRightClick: Bool)] = []
        drawItems.reserveCapacity(ripples.count)

        for ripple in ripples {
            let alpha = max(0.0, 1.0 - ripple.progress)
            guard alpha > 0.001 else { continue }
            let radius = (8.0 + ripple.progress * 24.0) * uiScale
            let cx = min(1.0, max(0.0, ripple.point.x)) * width
            // В CoreGraphics y=0 снизу, а CursorTrack хранит y=0 сверху
            let cy = (1.0 - min(1.0, max(0.0, ripple.point.y))) * height
            let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
            let padded = rect.insetBy(dx: -strokeWidth, dy: -strokeWidth)
            unionRect = unionRect.union(padded)
            drawItems.append((rect, alpha, ripple.isRightClick))
        }

        guard !drawItems.isEmpty, !unionRect.isNull else { return image }
        let clippedBox = unionRect.intersection(extent).integral
        guard let ctx = makeOverlayContext(width: Int(clippedBox.width), height: Int(clippedBox.height)) else {
            return image
        }

        ctx.translateBy(x: -clippedBox.origin.x, y: -clippedBox.origin.y)
        for item in drawItems {
            if item.isRightClick {
                ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.6, blue: 0.2, alpha: 0.26 * item.alpha))
                ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.65, blue: 0.25, alpha: 0.85 * item.alpha))
            } else {
                ctx.setFillColor(CGColor(srgbRed: 0.2, green: 0.6, blue: 1.0, alpha: 0.24 * item.alpha))
                ctx.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.72, blue: 1.0, alpha: 0.85 * item.alpha))
            }
            ctx.setLineWidth(strokeWidth)
            ctx.fillEllipse(in: item.rect)
            ctx.strokeEllipse(in: item.rect)
        }

        guard let cgOverlay = ctx.makeImage() else { return image }
        let overlayCI = CIImage(cgImage: cgOverlay)
            .transformed(by: CGAffineTransform(translationX: clippedBox.origin.x, y: clippedBox.origin.y))
        return overlayCI.composited(over: image).cropped(to: extent)
    }

    nonisolated static func applyTypingEffects(
        to image: CIImage,
        effects: [ActiveTypingEffect]
    ) -> CIImage {
        let extent = image.extent
        let width = extent.width
        let height = extent.height
        guard width > 16, height > 16 else { return image }

        let uiScale = max(0.75, min(2.5, height / 720.0))
        let strokeWidth = 2.0 * uiScale
        let glowPad = 6.0 * uiScale
        var unionRect = CGRect.null
        var drawItems: [(rect: CGRect, alpha: CGFloat)] = []
        drawItems.reserveCapacity(effects.count)

        for effect in effects {
            let alpha = max(0.0, 1.0 - effect.progress)
            guard alpha > 0.001 else { continue }
            let radius = (6.0 + effect.progress * 18.0) * uiScale
            let cx = min(1.0, max(0.0, effect.point.x)) * width
            let cy = (1.0 - min(1.0, max(0.0, effect.point.y))) * height
            let rect = CGRect(x: cx - radius, y: cy - radius, width: radius * 2, height: radius * 2)
            let padded = rect.insetBy(dx: -(strokeWidth + glowPad), dy: -(strokeWidth + glowPad))
            unionRect = unionRect.union(padded)
            drawItems.append((rect, alpha))
        }

        guard !drawItems.isEmpty, !unionRect.isNull else { return image }
        let clippedBox = unionRect.intersection(extent).integral
        guard let ctx = makeOverlayContext(width: Int(clippedBox.width), height: Int(clippedBox.height)) else {
            return image
        }

        ctx.translateBy(x: -clippedBox.origin.x, y: -clippedBox.origin.y)
        for item in drawItems {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: glowPad, color: CGColor(srgbRed: 1.0, green: 0.15, blue: 0.15, alpha: 0.55 * item.alpha))
            ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.2, blue: 0.2, alpha: 0.26 * item.alpha))
            ctx.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.22, blue: 0.22, alpha: 0.9 * item.alpha))
            ctx.setLineWidth(strokeWidth)
            ctx.fillEllipse(in: item.rect)
            ctx.strokeEllipse(in: item.rect)
            ctx.restoreGState()
        }

        guard let cgOverlay = ctx.makeImage() else { return image }
        let overlayCI = CIImage(cgImage: cgOverlay)
            .transformed(by: CGAffineTransform(translationX: clippedBox.origin.x, y: clippedBox.origin.y))
        return overlayCI.composited(over: image).cropped(to: extent)
    }
}
