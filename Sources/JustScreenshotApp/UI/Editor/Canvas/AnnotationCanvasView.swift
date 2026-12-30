import SwiftUI
import AppKit

/// Холст аннотаций: рисование, выбор, перемещение, resize и поворот.
/// Move/resize идут через локальный preview — модель коммитится только в onEnded.
public struct AnnotationCanvasView: View {
    public var model: AnnotationEditorModel
    public let baseImage: NSImage
    public let zoomScale: CGFloat
    public let blurredImage: NSImage?

    @State private var dragStart: CGPoint?
    @State private var dragCurrent: CGPoint?
    @State private var dragPoints: [CGPoint] = []
    @State private var mode: AnnotationDragMode = .idle
    @State private var snapshot: AnnotationItem?
    @State private var previewItem: AnnotationItem?
    @State private var lastClickTime: Date = .distantPast
    @State private var lastClickItemID: UUID?

    public init(
        model: AnnotationEditorModel,
        baseImage: NSImage,
        zoomScale: CGFloat = 1.0,
        blurredImage: NSImage? = nil
    ) {
        self.model = model
        self.baseImage = baseImage
        self.zoomScale = zoomScale
        self.blurredImage = blurredImage
    }

    private var interactions: AnnotationCanvasInteractions {
        AnnotationCanvasInteractions(zoomScale: zoomScale)
    }

    private func activeDisplayItems() -> [AnnotationItem] {
        guard let previewItem else { return model.items }
        return model.items.map { $0.id == previewItem.id ? previewItem : $0 }
    }

    public var body: some View {
        ZStack {
            Canvas { context, _ in
                var scaled = context
                scaled.scaleBy(x: zoomScale, y: zoomScale)

                let itemsToDraw = activeDisplayItems()
                let isCropPreview = model.selectedTool == .crop && model.isCropped
                var itemsContext = scaled
                if isCropPreview {
                    itemsContext.translateBy(x: model.appliedCropPointOffset.x, y: model.appliedCropPointOffset.y)
                }
                let itemBaseImage = isCropPreview ? model.currentBaseImage : baseImage
                let activeDrawingPreview: AnnotationItem? = {
                    if mode == .drawing, model.selectedTool != .select, model.selectedTool != .crop, let start = dragStart, let current = dragCurrent {
                        return makePreviewItem(start: start, end: current)
                    }
                    return nil
                }()
                var spotlightItems = itemsToDraw.filter { $0.tool == .spotlight }
                if let preview = activeDrawingPreview, preview.tool == .spotlight {
                    spotlightItems.append(preview)
                }
                var didDrawSpotlightScrim = false
                let resolvedBlur = blurredImage.map { scaled.resolve(Image(nsImage: $0)) }
                let blurSize = blurredImage?.size ?? .zero

                for item in itemsToDraw {
                    if item.tool == .spotlight, !didDrawSpotlightScrim {
                        AnnotationCanvasDrawer.drawCompositeSpotlightDim(
                            spotlights: spotlightItems,
                            canvasSize: itemBaseImage.size,
                            in: itemsContext
                        )
                        didDrawSpotlightScrim = true
                    }
                    var itemContext = itemsContext
                    AnnotationCanvasDrawer.applyRotation(of: item, to: &itemContext)
                    AnnotationCanvasDrawer.drawItem(
                        item,
                        in: &itemContext,
                        baseImage: itemBaseImage,
                        blurredImage: blurredImage,
                        resolvedBlur: resolvedBlur,
                        blurSize: blurSize
                    )
                }

                let selectedID = previewItem?.id ?? model.selectedItemID
                if let sel = itemsToDraw.first(where: { $0.id == selectedID }) {
                    AnnotationCanvasDrawer.drawSelection(sel, in: scaled, zoomScale: zoomScale, interactions: interactions)
                }

                if let preview = activeDrawingPreview {
                    var c = scaled
                    if preview.tool == .spotlight, !didDrawSpotlightScrim {
                        AnnotationCanvasDrawer.drawCompositeSpotlightDim(
                            spotlights: spotlightItems,
                            canvasSize: baseImage.size,
                            in: c
                        )
                    }
                    AnnotationCanvasDrawer.drawItem(
                        preview,
                        in: &c,
                        baseImage: baseImage,
                        blurredImage: blurredImage,
                        resolvedBlur: resolvedBlur,
                        blurSize: blurSize
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(
                model.selectedTool == .crop ? nil : DragGesture(minimumDistance: 0)
                    .onChanged { value in handleChanged(value) }
                    .onEnded { value in handleEnded(value) }
            )

            if model.selectedTool == .crop {
                let displaySize = CGSize(width: baseImage.size.width * zoomScale, height: baseImage.size.height * zoomScale)
                NormalizedCropOverlayView(
                    cropRect: Bindable(model).cropRect,
                    containerSize: displaySize,
                    contentRect: CGRect(origin: .zero, size: displaySize),
                    minPixelSize: 20,
                    handleSize: 14
                )
                .frame(width: displaySize.width, height: displaySize.height)
            }
        }
        .onChange(of: model.selectedTool) { _, _ in
            if mode != .idle {
                resetGestureState()
                model.endGestureEdit()
            }
        }
    }

    private func makePreviewItem(start: CGPoint, end: CGPoint) -> AnnotationItem {
        AnnotationItem(
            tool: model.selectedTool,
            startPoint: start,
            endPoint: end,
            color: model.selectedColor,
            lineWidth: model.lineWidth,
            text: model.textInputString.isEmpty ? L("editor.default_text") : model.textInputString,
            counterNumber: model.nextCounterNumber,
            fontSize: model.fontSize,
            scaleFactor: model.selectedTool == .magnifier ? 2.0 : 1.0,
            points: model.selectedTool == .pen ? dragPoints : []
        )
    }

    // MARK: - Жесты

    private func handleChanged(_ value: DragGesture.Value) {
        let loc = interactions.modelPoint(value.location)

        if dragStart == nil {
            let startLoc = interactions.modelPoint(value.startLocation)
            dragStart = startLoc
            beginGesture(at: startLoc)
        }

        guard let start = dragStart else { return }

        switch mode {
        case .idle:
            break
        case .drawing:
            dragCurrent = loc
            if model.selectedTool == .pen {
                if let last = dragPoints.last {
                    if hypot(loc.x - last.x, loc.y - last.y) >= 2.0 {
                        dragPoints.append(loc)
                    }
                } else {
                    dragPoints = [start, loc]
                }
            }
        case .moving:
            guard let snap = snapshot else { return }
            let dx = loc.x - start.x, dy = loc.y - start.y
            var moved = snap
            moved.startPoint = CGPoint(x: snap.startPoint.x + dx, y: snap.startPoint.y + dy)
            moved.endPoint = CGPoint(x: snap.endPoint.x + dx, y: snap.endPoint.y + dy)
            if !snap.points.isEmpty {
                moved.points = snap.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            }
            previewItem = moved
        case .handle(let h):
            guard let snap = snapshot else { return }
            previewItem = interactions.applyingHandle(h, snap: snap, to: loc)
        }
    }

    private func beginGesture(at startLoc: CGPoint) {
        if let sel = model.selectedItem, let h = interactions.hitHandle(of: sel, at: startLoc) {
            mode = .handle(h)
            snapshot = sel
            previewItem = sel
            model.beginGestureEdit()
            return
        }

        // Хит-тест существующих фигур выполняется только в режиме выбора (.select)
        if model.selectedTool == .select {
            let tolerance = 6.0 / max(zoomScale, 0.05)
            if let hit = model.items.reversed().first(where: { $0.contains(point: startLoc, tolerance: tolerance) }) {
                handleItemClick(hit)
                mode = .moving
                snapshot = hit
                previewItem = hit
                model.beginGestureEdit()
                return
            }

            model.selectItem(id: nil)
            mode = .idle
            snapshot = nil
            previewItem = nil
            return
        }

        model.selectItem(id: nil)
        mode = .drawing
        dragPoints = model.selectedTool == .pen ? [startLoc] : []
        snapshot = nil
        previewItem = nil
    }

    private func handleItemClick(_ hit: AnnotationItem) {
        let now = Date()
        let isDoubleClick = hit.id == lastClickItemID && now.timeIntervalSince(lastClickTime) < 0.35
        lastClickTime = now
        lastClickItemID = hit.id

        model.selectItem(id: hit.id)
        if isDoubleClick && hit.tool == .text {
            model.requestTextFocus()
        }
    }

    private func handleEnded(_ value: DragGesture.Value) {
        let finishedMode = mode
        let finishedSnap = snapshot
        let finishedPreview = previewItem
        let finishedStart = dragStart
        let finishedCurrent = dragCurrent
        let finishedPoints = dragPoints
        resetGestureState()

        switch finishedMode {
        case .moving, .handle:
            if let finishedPreview, finishedPreview != finishedSnap,
               let idx = model.items.firstIndex(where: { $0.id == finishedPreview.id }) {
                model.items[idx] = finishedPreview
            }
            model.endGestureEdit()

        case .drawing:
            guard model.selectedTool != .select, let start = finishedStart else { return }
            let end = finishedCurrent ?? interactions.modelPoint(value.location)
            commitNewItem(start: start, end: end, points: finishedPoints)

        case .idle:
            break
        }
    }

    private func resetGestureState() {
        dragStart = nil
        dragCurrent = nil
        dragPoints = []
        mode = .idle
        snapshot = nil
        previewItem = nil
    }

    private func commitNewItem(start: CGPoint, end: CGPoint, points: [CGPoint] = []) {
        let dist = hypot(end.x - start.x, end.y - start.y)
        var newItem: AnnotationItem?

        switch model.selectedTool {
        case .text:
            let text = model.textInputString.isEmpty ? L("editor.default_text") : model.textInputString
            newItem = AnnotationItem(
                tool: .text,
                startPoint: start,
                endPoint: CGPoint(x: start.x + 100, y: start.y + 30),
                color: model.selectedColor,
                lineWidth: model.lineWidth,
                text: text,
                fontSize: model.fontSize
            )
        case .counter:
            newItem = AnnotationItem(
                tool: .counter,
                startPoint: start,
                endPoint: start,
                color: model.selectedColor,
                lineWidth: model.lineWidth,
                counterNumber: model.nextCounterNumber,
                fontSize: model.fontSize
            )
        case .pen:
            let stroke = points.count >= 2 ? points : (dist >= 2 ? [start, end] : [])
            if stroke.count >= 2 {
                let item = AnnotationItem(
                    tool: .pen,
                    startPoint: stroke.first ?? start,
                    endPoint: stroke.last ?? end,
                    color: model.selectedColor,
                    lineWidth: model.lineWidth,
                    points: stroke
                )
                model.appendItem(item, select: false)
                return
            }
        case .select, .crop:
            break
        case .magnifier:
            if dist >= 4 {
                newItem = AnnotationItem(
                    tool: .magnifier,
                    startPoint: start,
                    endPoint: end,
                    color: model.selectedColor,
                    lineWidth: model.lineWidth,
                    scaleFactor: 2.0
                )
            }
        default:
            if dist >= 4 {
                newItem = AnnotationItem(
                    tool: model.selectedTool,
                    startPoint: start,
                    endPoint: end,
                    color: model.selectedColor,
                    lineWidth: model.lineWidth
                )
            }
        }

        if let item = newItem {
            model.appendItem(item, select: true, focusText: item.tool == .text)
        }
    }
}
