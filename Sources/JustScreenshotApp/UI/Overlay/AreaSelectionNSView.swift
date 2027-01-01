import Cocoa
import SwiftUI
import ScreenCaptureKit
import QuartzCore

/// Интерактивный оверлей: затемнение статичным слоем, прицел/рамка — отдельными CALayer.
final class AreaSelectionNSView: NSView {
    var screen: NSScreen
    var mode: OverlayMode
    var visibleWindows: [SCWindow]
    var onCompleteRect: (CGRect) -> Void
    var onCompleteWindow: (SCWindow) -> Void
    var onCancel: () -> Void
    var onNeedBackgroundSample: (() -> Void)?
    var onColorPicked: ((String) -> Void)?

    private(set) var paletteView: NSHostingView<CapturePalette>?
    var palette: CapturePaletteState? { paletteView?.rootView.state }
    var pickingColor: Bool { palette?.tool == .color }

    func isOverPalette(_ point: CGPoint) -> Bool {
        guard let host = paletteView, !host.isHidden else { return false }
        return host.frame.contains(point)
    }

    func installPalette(_ state: CapturePaletteState, action: @escaping (CapturePalette.Action) -> Void) {
        let host = PaletteFirstMouseHostingView(rootView: CapturePalette(
            state: state, canRepeat: AppSettings.shared.lastCapturedRect != nil, action: action
        ))
        paletteView = host
        addSubview(host)
        refreshPalette()
    }

    func refreshPalette() {
        guard let host = paletteView else { return }
        let state = host.rootView.state
        startPoint = nil
        mode = state.tool.overlayMode
        isWindowModeToggled = false
        isWindowPickClick = false
        let visible = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let size = host.fittingSize
        let scale = min(1, max(1, visible.width - 16) / max(1, size.width))
        let width = ceil(size.width * scale)
        let height = ceil(size.height * scale)
        host.frame = NSRect(x: floor(visible.midX - width / 2),
                            y: state.atBottom ? visible.minY + 16 : visible.maxY - height - 16,
                            width: width, height: height)
        host.bounds.size = size
        window?.invalidateCursorRects(for: self)
        window?.makeFirstResponder(self)
        if isWindowSelectionActive, let point = currentPoint {
            hoveredWindow = windowUnderCursor(at: point)
        } else {
            hoveredWindow = nil
        }
        requestSamplerIfNeeded()
        syncLayers()
    }

    var isDragging = false
    var isShiftPressed = false
    var isOptionPressed = false
    var isWindowPickClick = false
    var isWindowModeToggled = false
    var startPoint: CGPoint?
    var currentPoint: CGPoint?
    var hoveredWindow: SCWindow?
    var hasLoadedWindows = false
    var trackingArea: NSTrackingArea?
    var localFlagsMonitor: Any?
    var globalFlagsMonitor: Any?

    var isWindowSelectionActive: Bool {
        mode == .windowOnly || (!pickingColor && (isShiftPressed || isWindowModeToggled) && !isDragging)
    }

    var isColorLoupeActive: Bool {
        (pickingColor || (isOptionPressed && !isShiftPressed)) && !isDragging && mode == .areaOnly && hasSampler
    }

    var sampler: ScreenPixelSampler
    var hasSampler = false

    let layers = AreaSelectionLayerHost()

    init(
        frame: NSRect,
        screen: NSScreen,
        mode: OverlayMode,
        visibleWindows: [SCWindow],
        backgroundImage: CGImage? = nil,
        onCompleteRect: @escaping (CGRect) -> Void,
        onCompleteWindow: @escaping (SCWindow) -> Void,
        onCancel: @escaping () -> Void,
        onNeedBackgroundSample: (() -> Void)? = nil,
        onColorPicked: ((String) -> Void)? = nil
    ) {
        self.screen = screen
        self.mode = mode
        self.visibleWindows = visibleWindows.isEmpty ? [] : Self.sortedFrontToBack(visibleWindows)
        self.hasLoadedWindows = !visibleWindows.isEmpty
        self.sampler = ScreenPixelSampler(image: backgroundImage)
        self.hasSampler = backgroundImage != nil
        self.onCompleteRect = onCompleteRect
        self.onCompleteWindow = onCompleteWindow
        self.onCancel = onCancel
        self.onNeedBackgroundSample = onNeedBackgroundSample
        self.onColorPicked = onColorPicked
        super.init(frame: frame)

        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        if let root = layer {
            layers.install(in: root)
        }

        let mouseLoc = NSEvent.mouseLocation
        if NSMouseInRect(mouseLoc, screen.frame, false) {
            currentPoint = NSPoint(
                x: mouseLoc.x - screen.frame.origin.x,
                y: mouseLoc.y - screen.frame.origin.y
            )
        }
        syncLayers()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    isolated deinit {
        stopFlagsMonitoring()
    }

    func reconfigure(
        screen: NSScreen,
        mode: OverlayMode,
        visibleWindows: [SCWindow],
        backgroundImage: CGImage? = nil,
        onCompleteRect: @escaping (CGRect) -> Void,
        onCompleteWindow: @escaping (SCWindow) -> Void,
        onCancel: @escaping () -> Void,
        onNeedBackgroundSample: (() -> Void)? = nil,
        onColorPicked: ((String) -> Void)? = nil
    ) {
        self.screen = screen
        self.mode = mode
        self.visibleWindows = visibleWindows.isEmpty ? [] : Self.sortedFrontToBack(visibleWindows)
        self.hasLoadedWindows = !visibleWindows.isEmpty
        self.sampler = ScreenPixelSampler(image: backgroundImage)
        self.hasSampler = backgroundImage != nil
        self.onCompleteRect = onCompleteRect
        self.onCompleteWindow = onCompleteWindow
        self.onCancel = onCancel
        self.onNeedBackgroundSample = onNeedBackgroundSample
        self.onColorPicked = onColorPicked
        isDragging = false
        isWindowPickClick = false
        isWindowModeToggled = false
        isShiftPressed = NSEvent.modifierFlags.contains(.shift)
        isOptionPressed = NSEvent.modifierFlags.contains(.option)
        startPoint = nil
        hoveredWindow = nil

        let mouseLoc = NSEvent.mouseLocation
        if NSMouseInRect(mouseLoc, screen.frame, false) {
            currentPoint = NSPoint(
                x: mouseLoc.x - screen.frame.origin.x,
                y: mouseLoc.y - screen.frame.origin.y
            )
            if isWindowSelectionActive, let loc = currentPoint {
                hoveredWindow = windowUnderCursor(at: loc)
            }
        } else {
            currentPoint = nil
        }

        syncLayers()
        updateTrackingAreas()
        requestSamplerIfNeeded()
        startFlagsMonitoring()
    }

    func updateSampler(_ sampler: ScreenPixelSampler) {
        self.sampler = sampler
        hasSampler = true
        guard !isWindowSelectionActive, !isDragging else { return }
        syncLayers()
    }

    func updateVisibleWindows(_ windows: [SCWindow], alreadySorted: Bool = false) {
        visibleWindows = (windows.isEmpty || alreadySorted) ? windows : Self.sortedFrontToBack(windows)
        hasLoadedWindows = true
        guard isWindowSelectionActive else { return }
        if let loc = currentPoint {
            hoveredWindow = windowUnderCursor(at: loc)
        }
        syncLayers()
    }

    func resetOverlayState() {
        paletteView?.removeFromSuperview()
        paletteView = nil
        stopFlagsMonitoring()
        isHidden = false
        isDragging = false
        isShiftPressed = false
        isOptionPressed = false
        isWindowPickClick = false
        isWindowModeToggled = false
        startPoint = nil
        currentPoint = nil
        hoveredWindow = nil
        hasLoadedWindows = false
        visibleWindows = []
        sampler = ScreenPixelSampler(image: nil)
        hasSampler = false
        onNeedBackgroundSample = nil
        onColorPicked = nil
        onCompleteRect = { _ in }
        onCompleteWindow = { _ in }
        onCancel = {}
        syncLayers()
    }

    override func layout() {
        super.layout()
        syncLayers()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncLayers()
    }


    // MARK: - Geometry

    /// SCShareableContent не гарантирует z-order; Window Server — front→back.
    static func sortedFrontToBack(_ windows: [SCWindow]) -> [SCWindow] {
        guard !windows.isEmpty else { return [] }
        let order = frontToBackWindowOrder()
        return windows.sorted { lhs, rhs in
            let lhsRank = order[CGWindowID(lhs.windowID)] ?? .max
            let rhsRank = order[CGWindowID(rhs.windowID)] ?? .max
            if lhsRank != rhsRank {
                return lhsRank < rhsRank
            }
            return lhs.windowLayer > rhs.windowLayer
        }
    }

    static func frontToBackWindowOrder() -> [CGWindowID: Int] {
        guard let info = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return [:]
        }
        var order: [CGWindowID: Int] = [:]
        order.reserveCapacity(info.count)
        for (index, entry) in info.enumerated() {
            guard let number = entry[kCGWindowNumber as String] as? NSNumber else { continue }
            order[CGWindowID(truncatingIfNeeded: number.intValue)] = index
        }
        return order
    }

    func windowUnderCursor(at loc: CGPoint) -> SCWindow? {
        let mouse = ScreenCoordinateSpace.quartzPoint(fromScreenLocal: loc, screenFrame: screen.frame)
        return visibleWindows.first { $0.frame.contains(mouse) }
    }

    func selectionRect(from start: CGPoint, to current: CGPoint) -> CGRect {
        var dx = current.x - start.x
        var dy = current.y - start.y
        if isShiftPressed && isDragging {
            let side = max(abs(dx), abs(dy))
            dx = dx < 0 ? -side : side
            dy = dy < 0 ? -side : side
        }
        let target = CGPoint(x: start.x + dx, y: start.y + dy)
        return CGRect(
            x: min(start.x, target.x),
            y: min(start.y, target.y),
            width: abs(target.x - start.x),
            height: abs(target.y - start.y)
        ).intersection(bounds)
    }

    // MARK: - Layer sync

    func tipText() -> String {
        switch mode {
        case .windowOnly: return L("overlay.window_tip")
        case .areaOnly: return L("overlay.area_tip")
        case .recordingArea: return L("overlay.record_tip")
        }
    }

    func syncLayers() {
        var hole: CGRect?
        var borderRect: CGRect?
        var badge: String?
        var badgeColor: CGColor?
        var badgeNear: CGRect?
        var badgeOffset: CGPoint?
        var crosshairPoint: CGPoint?
        var loupePoint: CGPoint?
        var loupeImage: CGImage?
        var borderColor = CGColor(red: 0.2, green: 0.6, blue: 1.0, alpha: 1)
        var borderWidth: CGFloat = 2

        if let host = paletteView, host.isHidden != isDragging {
            host.isHidden = isDragging
            window?.invalidateCursorRects(for: self)
        }
        if !isDragging && currentPoint.map(isOverPalette) == true {
            // Не подсвечивать окно под кнопками панели.
        } else if isWindowSelectionActive, let hovered = hoveredWindow {
            let rect = ScreenCoordinateSpace.screenLocalRect(
                fromQuartzFrame: hovered.frame,
                screenFrame: screen.frame
            )
            hole = rect
            borderRect = rect
            badgeNear = rect
            let title = hovered.owningApplication?.applicationName
                ?? (hovered.title ?? L("overlay.window_fallback"))
            if mode == .recordingArea {
                badge = L("overlay.record_window_badge", title)
                borderColor = CGColor(red: 1.0, green: 0.25, blue: 0.25, alpha: 1)
            } else {
                badge = L("overlay.window_badge", title)
                borderColor = CGColor(red: 0.1, green: 0.7, blue: 1.0, alpha: 1)
            }
            borderWidth = 3
        } else if isDragging, let start = startPoint, let current = currentPoint {
            let rect = selectionRect(from: start, to: current)
            hole = rect
            borderRect = rect
            badgeNear = rect
            if mode == .recordingArea {
                badge = L("overlay.record_badge", Int(rect.width), Int(rect.height))
                borderColor = CGColor(red: 1.0, green: 0.25, blue: 0.25, alpha: 1)
            } else {
                badge = L("overlay.area_badge", Int(rect.width), Int(rect.height))
            }
        } else if !isWindowSelectionActive, let point = currentPoint {
            let screenPoint = CGPoint(x: point.x, y: bounds.height - point.y)
            let sample = (mode == .areaOnly && hasSampler) ? sampler.getPixelSample(at: screenPoint, viewBounds: bounds) : nil
            if let sample {
                badge = "X: \(Int(point.x))  Y: \(Int(screenPoint.y))  \(sample.hex)"
                badgeColor = sample.cgColor
            } else {
                badge = "X: \(Int(point.x))  Y: \(Int(screenPoint.y))"
            }

            if isColorLoupeActive,
               let capturedLoupe = sampler.makeLoupeImage(at: screenPoint, viewBounds: bounds, gridRadius: 7) {
                loupePoint = point
                loupeImage = capturedLoupe
                badgeNear = CGRect(x: point.x - 60, y: point.y - 60, width: 120, height: 120)
                badgeOffset = nil
            } else {
                crosshairPoint = point
                badgeNear = CGRect(x: point.x, y: point.y, width: 1, height: 1)
                badgeOffset = CGPoint(x: 14, y: 14)
            }
        }

        let topSafeInset = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        let scale = window?.backingScaleFactor ?? screen.backingScaleFactor

        layers.apply(
            snapshot: AreaSelectionLayerHost.Snapshot(
                bounds: bounds,
                mode: mode,
                isRoundedBorder: isWindowSelectionActive,
                hole: hole,
                borderRect: borderRect,
                borderColor: borderColor,
                borderWidth: borderWidth,
                badge: badge,
                badgeColor: badgeColor,
                badgeNear: badgeNear,
                badgeOffset: badgeOffset,
                crosshairPoint: crosshairPoint,
                loupePoint: loupePoint,
                loupeImage: loupeImage,
                tipText: paletteView == nil ? tipText() : "",
                scale: scale,
                topSafeInset: topSafeInset
            )
        )
    }
}

/// NSHostingView палитры, принимающий первый клик без предварительной активации окна оверлея
private final class PaletteFirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
