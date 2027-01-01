import Testing
import Foundation
import AppKit
import CoreImage
@testable import JustScreenshotApp

@Suite("Annotation Editor & Vision Tests", .serialized)
struct AnnotationEditorAndVisionTests {

    @Test @MainActor func testEditorUnsavedChangesTracking() {
        let image = makeSolidNSImage(size: NSSize(width: 100, height: 100), color: .white)
        let item = CapturedItem(image: image, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        let model = AnnotationEditorModel(capturedItem: item)
        model.finishInitialLoading()
        #expect(!model.hasUnsavedChanges)

        model.commitItemsMutation { items in
            items.append(AnnotationItem(tool: .arrow, startPoint: .zero, endPoint: CGPoint(x: 50, y: 50)))
        }
        #expect(model.hasUnsavedChanges)

        model.markSaved()
        #expect(!model.hasUnsavedChanges)
    }

    @Test @MainActor func testConfirmCloseSavesUnsavedEditsToHistory() {
        let image = makeSolidNSImage(size: NSSize(width: 100, height: 100), color: .white)
        let item = CapturedItem(image: image, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        let model = AnnotationEditorModel(capturedItem: item)
        model.finishInitialLoading()

        let windowManager = AppWindowManager.shared
        let beforeIDs = Set(HistoryStore.shared.entries.map(\.id))
        defer {
            let afterIDs = HistoryStore.shared.entries.map(\.id)
            for id in afterIDs where !beforeIDs.contains(id) {
                HistoryStore.shared.delete(id: id)
            }
        }

        let window = NSWindow()
        let closedWithoutChanges = windowManager.confirmCloseIfNeeded(model: model, window: window)
        #expect(closedWithoutChanges)
        #expect(Set(HistoryStore.shared.entries.map(\.id)) == beforeIDs)

        model.commitItemsMutation { items in
            items.append(AnnotationItem(tool: .rectangle, startPoint: .zero, endPoint: CGPoint(x: 40, y: 40)))
        }
        #expect(model.hasUnsavedChanges)

        let closedWithChanges = windowManager.confirmCloseIfNeeded(model: model, window: window)
        #expect(closedWithChanges)
        #expect(!model.hasUnsavedChanges)
        #expect(HistoryStore.shared.entries.count == beforeIDs.count + 1)
    }

    @Test @MainActor func testSinglePassBackdropRendering() {
        let size = NSSize(width: 200, height: 150)
        let image = makeSolidNSImage(size: size, color: .red, scale: 2.0)

        let item = AnnotationItem(tool: .arrow, startPoint: CGPoint(x: 10, y: 10), endPoint: CGPoint(x: 50, y: 50))
        let rendered = AnnotationRenderer.render(
            baseImage: image,
            items: [item],
            backdrop: .aurora,
            padding: 30,
            cornerRadius: 12,
            shadowRadius: 16,
            shadow: true
        )

        #expect(abs(rendered.size.width - 260) < 0.1)
        #expect(abs(rendered.size.height - 210) < 0.1)
    }

    @Test @MainActor func testWindowFrameMockupRendering() {
        let size = NSSize(width: 200, height: 100)
        let image = makeSolidNSImage(size: size, color: .gray)

        let rendered = AnnotationRenderer.render(
            baseImage: image,
            items: [],
            backdrop: nil,
            padding: 0,
            cornerRadius: 10,
            shadowRadius: 0,
            shadow: false,
            showWindowFrame: true
        )

        #expect(abs(rendered.size.width - 200) < 0.1)
        #expect(abs(rendered.size.height - 130) < 0.1)
    }

    @Test @MainActor func testCropToolAndUnifiedChronologicalUndo() {
        let size = NSSize(width: 100, height: 100)
        let image = makeSolidNSImage(size: size, color: .white, scale: 2.0)

        let item = CapturedItem(image: image, rect: CGRect(origin: .zero, size: size))
        let model = AnnotationEditorModel(capturedItem: item)
        model.finishInitialLoading()

        model.appendItem(AnnotationItem(tool: .counter, startPoint: CGPoint(x: 35, y: 35), endPoint: CGPoint(x: 35, y: 35), counterNumber: model.nextCounterNumber))
        #expect(model.nextCounterNumber == 2)

        model.cropRect = CGRect(x: 0.2, y: 0.2, width: 0.5, height: 0.5)
        model.applyCrop()
        #expect(abs(model.currentBaseImage.size.width - 50) < 0.5)
        #expect(abs(model.currentBaseImage.size.height - 50) < 0.5)
        #expect(abs(model.items[0].startPoint.x - 15) < 0.5)

        let curved = AnnotationItem(tool: .curvedArrow, startPoint: CGPoint(x: 5, y: 5), endPoint: CGPoint(x: 40, y: 40), curveOffset: 36)
        model.appendItem(curved)
        model.duplicateSelected()
        #expect(model.items.count == 3)
        #expect(model.items[2].curveOffset == 36)

        model.undo()
        #expect(model.items.count == 2)
        model.undo()
        #expect(model.items.count == 1)
        model.undo()
        #expect(abs(model.currentBaseImage.size.width - 100) < 0.5)
        #expect(abs(model.items[0].startPoint.x - 35) < 0.5)
        model.undo()
        #expect(model.items.isEmpty)
        #expect(model.nextCounterNumber == 1)
    }

    @Test func testHollowShapeOutlineHitTesting() {
        let hollowRect = AnnotationItem(
            tool: .rectangle,
            startPoint: CGPoint(x: 100, y: 100),
            endPoint: CGPoint(x: 300, y: 300),
            lineWidth: 4
        )
        #expect(hollowRect.contains(point: CGPoint(x: 100, y: 200), tolerance: 6))
        #expect(!hollowRect.contains(point: CGPoint(x: 200, y: 200), tolerance: 6))

        let hollowEllipse = AnnotationItem(
            tool: .ellipse,
            startPoint: CGPoint(x: 100, y: 100),
            endPoint: CGPoint(x: 300, y: 300),
            lineWidth: 4
        )
        #expect(hollowEllipse.contains(point: CGPoint(x: 200, y: 100), tolerance: 6))
        #expect(!hollowEllipse.contains(point: CGPoint(x: 200, y: 200), tolerance: 6))
    }

    @Test @MainActor func testQRCodeDetection() async throws {
        let filter = try #require(CIFilter(name: "CIQRCodeGenerator"))
        let payload = "https://justscreenshot.app"
        filter.setValue(payload.data(using: .utf8), forKey: "inputMessage")
        let output = try #require(filter.outputImage)

        let rep = NSCIImageRep(ciImage: output)
        let qrImage = NSImage(size: NSSize(width: 120, height: 120))
        qrImage.addRepresentation(rep)

        let detected = await TextRecognizer.detectQRCodes(in: qrImage)
        #expect(detected.contains(payload))
    }

    @Test @MainActor func testTextRecognizerRetinaPointCoordinates() async {
        let pointSize = NSSize(width: 420, height: 110)
        let retinaImage = makeTextNSImage(text: "Contact: alice@example.com", pointSize: pointSize, scale: 2.0)

        let regions = await TextRecognizer.findSensitiveRegions(in: retinaImage)
        #expect(!regions.isEmpty)
        for rect in regions {
            #expect(rect.minX >= 0 && rect.maxX <= pointSize.width + 0.5)
            #expect(rect.minY >= 0 && rect.maxY <= pointSize.height + 0.5)
        }
    }

    @Test @MainActor func testPinnedWindowClickThroughAndUnlock() throws {
        let size = NSSize(width: 100, height: 100)
        let image = makeSolidNSImage(size: size, color: .white)
        let testID = UUID()

        let wm = AppWindowManager.shared
        wm.pin(image: image, id: testID)

        let pinEntry = try #require(wm.windowRegistry.pins.first)
        let pinID = pinEntry.key
        let window = pinEntry.value.managed.window
        defer { wm.closePin(id: pinID) }

        wm.setPinClickThrough(id: pinID, isLocked: true)
        #expect(wm.hasLockedPins)
        #expect(pinEntry.value.state.isClickThrough)
        #expect(window.ignoresMouseEvents == true)

        wm.unlockAllPins()
        #expect(!wm.hasLockedPins)
        #expect(!pinEntry.value.state.isClickThrough)
        #expect(window.ignoresMouseEvents == false)
    }

    @Test func testCapturePaletteUsesCorrectSelectionModes() {
        #expect(CaptureTool.text.overlayMode == .areaOnly)
        #expect(CaptureTool.color.overlayMode == .areaOnly)
        #expect(CaptureTool.video.overlayMode == .recordingArea)
        #expect(CaptureTool.window.overlayMode == .windowOnly)
        #expect(CaptureTool.area.overlayMode == .areaOnly)
    }

    @Test @MainActor func testAppendItemSwitchesToSelectTool() {
        let previousTool = EditorPreferences.tool
        defer { EditorPreferences.tool = previousTool }

        let image = makeSolidNSImage(size: NSSize(width: 100, height: 100), color: .white)
        let item = CapturedItem(image: image, rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        let model = AnnotationEditorModel(capturedItem: item)
        model.selectTool(.rectangle)

        let rect = AnnotationItem(tool: .rectangle, startPoint: CGPoint(x: 10, y: 10), endPoint: CGPoint(x: 50, y: 50))
        model.appendItem(rect)

        #expect(model.selectedTool == .select)
        #expect(model.selectedItemID == rect.id)
        #expect(EditorPreferences.tool == .rectangle)
    }

    @Test @MainActor func testClosePinClosesWindowAndClearsMetadata() throws {
        let wm = AppWindowManager.shared
        let sourceID = UUID()
        let img = makeSolidNSImage(size: NSSize(width: 200, height: 150), color: .systemBlue)

        wm.pin(image: img, id: sourceID)
        let pinEntry = try #require(wm.pins.first { $0.value.sourceItemID == sourceID })
        let pinID = pinEntry.key
        let window = pinEntry.value.managed.window

        wm.setPinClickThrough(id: pinID, isLocked: true)
        #expect(wm.hasLockedPins)

        wm.closePin(id: pinID)
        #expect(wm.pins[pinID] == nil)
        #expect(!wm.hasLockedPins)
        #expect(window.contentView == nil)
        #expect(window.delegate == nil)
        #expect(!window.isVisible)
    }

    @Test func testCardLuhnValidation() {
        #expect(TextRecognizer.passesLuhnCheck("4532-0151-1283-0366"))
        #expect(TextRecognizer.passesLuhnCheck("4111 1111 1111 1111"))
        #expect(!TextRecognizer.passesLuhnCheck("4111 1111 1111 1112"))
        #expect(!TextRecognizer.passesLuhnCheck("123456"))
    }

    @Test @MainActor func testOnboardingWindowManagedLifecycle() throws {
        let wm = AppWindowManager.shared
        wm.onboardingWindow?.closeSilently(runOnClose: true)
        #expect(wm.onboardingWindow == nil)

        wm.showOnboarding()
        let managed = try #require(wm.onboardingWindow)
        #expect(managed.window.isReleasedWhenClosed == false)
        #expect(managed.window.contentView != nil)

        managed.closeSilently(runOnClose: true)
        #expect(wm.onboardingWindow == nil)
        #expect(managed.window.contentView == nil)
        #expect(managed.window.delegate == nil)
    }

    @Test func testCounterSizeScalesBoundingBox() {
        let tiny = AnnotationItem(tool: .counter, startPoint: CGPoint(x: 50, y: 50), endPoint: CGPoint(x: 50, y: 50), counterNumber: 1, fontSize: 6)
        let small = AnnotationItem(tool: .counter, startPoint: CGPoint(x: 50, y: 50), endPoint: CGPoint(x: 50, y: 50), counterNumber: 1, fontSize: 12)
        let large = AnnotationItem(tool: .counter, startPoint: CGPoint(x: 50, y: 50), endPoint: CGPoint(x: 50, y: 50), counterNumber: 1, fontSize: 36)
        #expect(tiny.counterRadius < small.counterRadius)
        #expect(large.counterRadius > small.counterRadius)
        #expect(large.boundingBox.width > small.boundingBox.width)
        #expect(abs(large.boundingBox.midX - 50) < 0.01)
        #expect(abs(large.boundingBox.midY - 50) < 0.01)
    }

    @Test @MainActor func testRestoredEditorStateDoesNotOverwritePreferences() {
        let origShowBackdrop = EditorPreferences.showBackdrop
        let origPreset = EditorPreferences.backdropPreset
        let origPadding = EditorPreferences.backdropPadding
        let origCorner = EditorPreferences.backdropCornerRadius
        let origShadowRadius = EditorPreferences.backdropShadowRadius
        let origAddShadow = EditorPreferences.addShadow
        let origWindowFrame = EditorPreferences.showWindowFrame
        defer {
            EditorPreferences.showBackdrop = origShowBackdrop
            EditorPreferences.backdropPreset = origPreset
            EditorPreferences.backdropPadding = origPadding
            EditorPreferences.backdropCornerRadius = origCorner
            EditorPreferences.backdropShadowRadius = origShadowRadius
            EditorPreferences.addShadow = origAddShadow
            EditorPreferences.showWindowFrame = origWindowFrame
        }

        EditorPreferences.showBackdrop = true
        EditorPreferences.backdropPreset = .aurora
        EditorPreferences.backdropPadding = 48
        EditorPreferences.backdropCornerRadius = 12
        EditorPreferences.backdropShadowRadius = 24
        EditorPreferences.addShadow = true
        EditorPreferences.showWindowFrame = false

        let restoredState = AnnotationEditorState(
            items: [],
            nextCounterNumber: 1,
            showBackdrop: false,
            backdropPresetKey: BackdropPreset.sunset.storageKey,
            backdropPadding: 10,
            backdropCornerRadius: 4,
            backdropShadowRadius: 6,
            addShadow: false,
            showWindowFrame: true,
            sourcePointSize: CGSize(width: 80, height: 60)
        )
        let image = makeSolidNSImage(size: CGSize(width: 80, height: 60), color: .white)
        let model = AnnotationEditorModel(
            capturedItem: CapturedItem(image: image, rect: .zero),
            restoredState: restoredState
        )
        model.finishInitialLoading()
        model.flushPendingEdits()

        #expect(EditorPreferences.showBackdrop == true)
        #expect(EditorPreferences.backdropPreset == .aurora)
        #expect(EditorPreferences.backdropPadding == 48)
        #expect(EditorPreferences.backdropCornerRadius == 12)
        #expect(EditorPreferences.backdropShadowRadius == 24)
        #expect(EditorPreferences.addShadow == true)
        #expect(EditorPreferences.showWindowFrame == false)
    }

    @Test @MainActor func testLiveCropReeditExpandAndCancel() {
        let originalSize = CGSize(width: 200, height: 100)
        let original = makeSolidNSImage(size: originalSize, color: .white, scale: 2.0)
        let model = AnnotationEditorModel(capturedItem: CapturedItem(image: original, rect: .zero))
        model.finishInitialLoading()
        model.appendItem(AnnotationItem(tool: .arrow, startPoint: CGPoint(x: 60, y: 30), endPoint: CGPoint(x: 120, y: 70)))

        // Первый кроп: (0.25, 0.2, 0.5, 0.6) -> offset (50, 20), size (100, 60)
        model.selectTool(.crop)
        #expect(model.cropRect == CGRect(x: 0, y: 0, width: 1, height: 1))
        model.cropRect = CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        model.applyCrop()
        #expect(model.isCropped)
        #expect(abs(model.currentBaseImage.size.width - 100) < 0.5)
        #expect(abs(model.currentBaseImage.size.height - 60) < 0.5)
        #expect(abs(model.items[0].startPoint.x - 10) < 0.5)
        #expect(abs(model.items[0].startPoint.y - 10) < 0.5)
        model.markSaved()

        // Повторный вход в Crop показывает текущую применённую рамку
        model.selectTool(.crop)
        #expect(model.cropRect == model.appliedCropRect)

        // Отмена не меняет текущий кроп и не помечает документ изменённым
        model.cropRect = CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9)
        model.cancelCrop()
        #expect(model.selectedTool == .select)
        #expect(!model.hasUnsavedChanges)
        #expect(abs(model.currentBaseImage.size.width - 100) < 0.5)
        #expect(abs(model.appliedCropRect.origin.x - 0.25) < 0.001)

        // Расширение кропа наружу напрямую от оригинала: (0.1, 0.1, 0.8, 0.8) -> offset (20, 10), size (160, 80)
        model.selectTool(.crop)
        model.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        model.applyCrop()
        #expect(model.isCropped)
        #expect(abs(model.currentBaseImage.size.width - 160) < 0.5)
        #expect(abs(model.currentBaseImage.size.height - 80) < 0.5)
        #expect(abs(model.items[0].startPoint.x - 40) < 0.5)
        #expect(abs(model.items[0].startPoint.y - 20) < 0.5)

        // Растягивание рамки на весь кадр сбрасывает кроп к оригиналу
        model.selectTool(.crop)
        model.cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
        model.applyCrop()
        #expect(!model.isCropped)
        #expect(abs(model.currentBaseImage.size.width - originalSize.width) < 0.5)
        #expect(abs(model.currentBaseImage.size.height - originalSize.height) < 0.5)
        #expect(abs(model.items[0].startPoint.x - 60) < 0.5)
        #expect(abs(model.items[0].startPoint.y - 30) < 0.5)
    }

    @Test @MainActor func blurFilterCacheRespectsRadiusAndEditorRevisionIsMonotonic() throws {
        let img = makeSolidNSImage(size: NSSize(width: 64, height: 64), color: .systemRed)
        let cg = try #require(ImageExporter.cgImage(from: img))
        let key = "test-blur-\(UUID().uuidString)"
        let r2 = try #require(BlurFilter.makeBlurredCGImage(from: cg, radius: 2, cacheKey: key))
        let r20 = try #require(BlurFilter.makeBlurredCGImage(from: cg, radius: 20, cacheKey: key))
        #expect(r2 !== r20)

        let model = AnnotationEditorModel(capturedItem: CapturedItem(image: makeSolidNSImage(size: NSSize(width: 200, height: 100), color: .systemBlue), rect: .zero))
        model.selectTool(.crop)
        model.cropRect = CGRect(x: 0.0, y: 0.0, width: 0.5, height: 0.5)
        model.applyCrop()
        let revAfterFirstCrop = model.imageRevision

        model.undo()
        let revAfterUndo = model.imageRevision
        #expect(revAfterUndo > revAfterFirstCrop)

        model.selectTool(.crop)
        model.cropRect = CGRect(x: 0.5, y: 0.5, width: 0.5, height: 0.5)
        model.applyCrop()
        #expect(model.imageRevision > revAfterUndo)
    }

    @Test @MainActor func overlappingLiveUpdateAndDragPreserveUndoHistory() {
        let model = AnnotationEditorModel(capturedItem: CapturedItem(image: makeSolidNSImage(size: NSSize(width: 200, height: 100), color: .white), rect: .zero))
        let itemA = AnnotationItem(tool: .rectangle, startPoint: CGPoint(x: 10, y: 10), endPoint: CGPoint(x: 50, y: 50))
        let itemB = AnnotationItem(tool: .ellipse, startPoint: CGPoint(x: 80, y: 10), endPoint: CGPoint(x: 120, y: 50))
        model.commitItemsMutation { list in
            list.append(itemA)
            list.append(itemB)
        }

        // Live edit on item A (debounce task pending)
        model.selectItem(id: itemA.id)
        model.liveUpdateSelected { $0.lineWidth = 8 }

        // Immediately switch to item B and drag it before debounce fires
        model.selectItem(id: itemB.id)
        model.beginGestureEdit()
        if let idx = model.items.firstIndex(where: { $0.id == itemB.id }) {
            model.items[idx].startPoint = CGPoint(x: 100, y: 20)
        }
        model.endGestureEdit()

        // Undo reverts item B drag first, then item A lineWidth
        model.undo()
        #expect(model.items.first(where: { $0.id == itemB.id })?.startPoint == CGPoint(x: 80, y: 10))
        #expect(model.items.first(where: { $0.id == itemA.id })?.lineWidth == 8)

        model.undo()
        #expect(model.items.first(where: { $0.id == itemA.id })?.lineWidth == 4)
    }

    @Test @MainActor func penAndLineToolsHitTestPersistAndShiftOnCrop() throws {
        let penStroke = AnnotationItem(
            tool: .pen,
            startPoint: CGPoint(x: 20, y: 20),
            endPoint: CGPoint(x: 80, y: 60),
            color: .red,
            lineWidth: 4,
            points: [CGPoint(x: 20, y: 20), CGPoint(x: 50, y: 20), CGPoint(x: 80, y: 60)]
        )
        #expect(penStroke.contains(point: CGPoint(x: 35, y: 21), tolerance: 4))
        #expect(!penStroke.contains(point: CGPoint(x: 20, y: 60), tolerance: 4))

        let saved = SavedAnnotationItem(from: penStroke)
        let data = try JSONEncoder().encode(saved)
        let decoded = try JSONDecoder().decode(SavedAnnotationItem.self, from: data)
        let restored = try #require(decoded.toAnnotationItem())
        #expect(restored.tool == .pen)
        #expect(restored.points == penStroke.points)

        let lineItem = AnnotationItem(
            tool: .line,
            startPoint: CGPoint(x: 10, y: 10),
            endPoint: CGPoint(x: 90, y: 10),
            color: .blue,
            lineWidth: 3
        )
        #expect(lineItem.isLineLike)
        #expect(lineItem.contains(point: CGPoint(x: 50, y: 11), tolerance: 4))

        let model = AnnotationEditorModel(capturedItem: CapturedItem(image: makeSolidNSImage(size: NSSize(width: 200, height: 100), color: .white), rect: .zero))
        model.appendItem(penStroke, select: false)
        model.selectTool(.crop)
        model.cropRect = CGRect(x: 0.1, y: 0.1, width: 0.8, height: 0.8)
        model.applyCrop()
        #expect(abs(model.items[0].points[0].x - 0) < 0.5)
        #expect(abs(model.items[0].points[0].y - 10) < 0.5)
    }

    @Test @MainActor func downscaledTo1xConvertsRetinaAndPreserves1x() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try #require(CGContext(
            data: nil,
            width: 200,
            height: 100,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        let cg = try #require(ctx.makeImage())
        let retina = NSImage(cgImage: cg, size: NSSize(width: 100, height: 50))
        let downscaled = ImageExporter.downscaledTo1x(retina)
        let downCG = try #require(ImageExporter.cgImage(from: downscaled))
        #expect(downCG.width == 100)
        #expect(downCG.height == 50)

        let standard = NSImage(cgImage: cg, size: NSSize(width: 200, height: 100))
        let unchanged = ImageExporter.downscaledTo1x(standard)
        let unchangedCG = try #require(ImageExporter.cgImage(from: unchanged))
        #expect(unchangedCG.width == 200)
        #expect(unchangedCG.height == 100)
    }

    @Test @MainActor func emptyTextAnnotationSizeMatchesEffectiveText() {
        let item = AnnotationItem(tool: .text, startPoint: .zero, endPoint: .zero, color: .red, lineWidth: 2, text: "", fontSize: 24)
        let expected = (item.effectiveText as NSString).size(withAttributes: [.font: NSFont.boldSystemFont(ofSize: item.fontSize)])
        #expect(item.textSize == CGSize(width: ceil(expected.width), height: ceil(expected.height)))
    }
}
