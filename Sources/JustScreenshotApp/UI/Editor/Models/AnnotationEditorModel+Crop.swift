import SwiftUI
import AppKit
import Observation

extension AnnotationEditorModel {
    // MARK: - Обрезка (Crop)

    static func isSubRect(_ rect: CGRect) -> Bool {
        rect.origin.x > 0.001 || rect.origin.y > 0.001 || rect.width < 0.999 || rect.height < 0.999
    }

    static func cropImage(_ original: NSImage, toNormalizedRect normRect: CGRect) -> (image: NSImage, pointOffset: CGPoint)? {
        let imgW = original.size.width
        let imgH = original.size.height
        guard imgW > 0, imgH > 0 else { return nil }

        let nx = min(max(0, normRect.origin.x), 0.99)
        let ny = min(max(0, normRect.origin.y), 0.99)
        let nw = min(1.0 - nx, max(0.01, normRect.width))
        let nh = min(1.0 - ny, max(0.01, normRect.height))

        let pointRect = CGRect(
            x: nx * imgW,
            y: ny * imgH,
            width: nw * imgW,
            height: nh * imgH
        )

        guard let cg = ImageExporter.cgImage(from: original) else { return nil }
        let scaleX = CGFloat(cg.width) / imgW
        let scaleY = CGFloat(cg.height) / imgH

        let cgBounds = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        let cgCropRect = CGRect(
            x: pointRect.origin.x * scaleX,
            y: pointRect.origin.y * scaleY,
            width: pointRect.width * scaleX,
            height: pointRect.height * scaleY
        ).integral.intersection(cgBounds)

        guard !cgCropRect.isNull, cgCropRect.width >= 1, cgCropRect.height >= 1,
              let croppedCG = cg.cropping(to: cgCropRect) else { return nil }

        let newPointSize = NSSize(
            width: cgCropRect.width / max(scaleX, 0.01),
            height: cgCropRect.height / max(scaleY, 0.01)
        )
        let rep = NSBitmapImageRep(cgImage: croppedCG)
        rep.size = newPointSize
        let newImage = NSImage(size: newPointSize)
        newImage.addRepresentation(rep)

        let offset = CGPoint(
            x: cgCropRect.origin.x / max(scaleX, 0.01),
            y: cgCropRect.origin.y / max(scaleY, 0.01)
        )
        return (newImage, offset)
    }

    public func cancelCrop() {
        cropRect = appliedCropRect
        selectedTool = .select
    }

    public func resetCrop() {
        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard isCropped else { return }
        flushPendingGestureIfDifferent()

        let baseline = captureSnapshot()
        pushUndoSnapshot(baseline)

        let restoreOffset = appliedCropPointOffset
        imageRevision += 1
        currentBaseImage = capturedItem.image
        appliedCropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        appliedCropPointOffset = .zero
        items = Self.shiftedItems(items, dx: restoreOffset.x, dy: restoreOffset.y)
        selectedItemID = nil
        markModified()
    }

    public func applyCrop() {
        flushPendingGestureIfDifferent()
        guard cropRect.width > 0.01, cropRect.height > 0.01 else { return }

        let nx = min(max(0, cropRect.origin.x), 0.99)
        let ny = min(max(0, cropRect.origin.y), 0.99)
        let nw = min(1.0 - nx, max(0.01, cropRect.width))
        let nh = min(1.0 - ny, max(0.01, cropRect.height))
        let nextAppliedCrop = CGRect(x: nx, y: ny, width: nw, height: nh)

        if !Self.isSubRect(nextAppliedCrop) {
            if isCropped {
                resetCrop()
            }
            selectedTool = .select
            return
        }

        if Self.rectsAlmostEqual(nextAppliedCrop, appliedCropRect) {
            selectedTool = .select
            return
        }

        guard let result = Self.cropImage(capturedItem.image, toNormalizedRect: nextAppliedCrop) else { return }

        let baseline = captureSnapshot()
        pushUndoSnapshot(baseline)

        let deltaX = result.pointOffset.x - appliedCropPointOffset.x
        let deltaY = result.pointOffset.y - appliedCropPointOffset.y
        imageRevision += 1
        currentBaseImage = result.image
        appliedCropRect = nextAppliedCrop
        appliedCropPointOffset = result.pointOffset
        items = Self.shiftedItems(items, dx: -deltaX, dy: -deltaY)
        cropRect = nextAppliedCrop
        selectedTool = .select
        selectedItemID = nil
        markModified()
    }

}
