import Cocoa
import SwiftUI
import ScreenCaptureKit
import QuartzCore

/// Интерактивный оверлей: затемнение статичным слоем, прицел/рамка — отдельными CALayer.
final class AreaSelectionNSView: NSView {
    private var screen: NSScreen
    private var mode: OverlayMode
    private var visibleWindows: [SCWindow]
    private var onCompleteRect: (CGRect) -> Void
    private var onCompleteWindow: (SCWindow) -> Void
    private var onCancel: () -> Void
    private var onNeedBackgroundSample: (() -> Void)?
    private var onColorPicked: ((String) -> Void)?

    private(set) var paletteView: NSHostingView<CapturePalette>?
    private var palette: CapturePaletteState? { paletteView?.rootView.state }
    private var pickingColor: Bool { palette?.tool == .color }

    private func isOverPalette(_ point: CGPoint) -> Bool {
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

    private var isDragging = false
    private var isShiftPressed = false
    private var isOptionPressed = false
    private var isWindowPickClick = false
    private var isWindowModeToggled = false
    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var hoveredWindow: SCWindow?
    private var hasLoadedWindows = false
    private var trackingArea: NSTrackingArea?
    private var localFlagsMonitor: Any?
    private var globalFlagsMonitor: Any?

    private var isWindowSelectionActive: Bool {
        mode == .windowOnly || (!pickingColor && (isShiftPressed || isWindowModeToggled) && !isDragging)
    }

    private var isColorLoupeActive: Bool {
        (pickingColor || (isOptionPressed && !isShiftPressed)) && !isDragging && mode == .areaOnly && hasSampler
    }

    private var sampler: ScreenPixelSampler
    private var hasSampler = false

    private let layers = AreaSelectionLayerHost()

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

    // MARK: - Tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        trackingArea = area
        addTrackingArea(area)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .crosshair)
        if let host = paletteView, !host.isHidden { addCursorRect(host.frame, cursor: .arrow) }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
        requestSamplerIfNeeded()
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel()
    }

    override func keyDown(with event: NSEvent) {
        if let host = paletteView,
           event.modifierFlags.isDisjoint(with: [.command, .control, .option, .shift]),
           let action = CapturePalette.Action.numberKey(event.keyCode) {
            guard !event.isARepeat, !host.isHidden, !isDragging,
                  startPoint == nil, !isWindowPickClick else { return }
            guard action != .repeatLast || host.rootView.canRepeat else { return }
            host.rootView.action(action)
            return
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 53: // Escape
            onCancel()
        case 49: // Space: переключение область ↔ окно (как в macOS ⌘⇧4)
            if let host = paletteView, !isDragging, !event.isARepeat {
                let tool = host.rootView.state.tool
                if tool == .area || tool == .window {
                    host.rootView.action(.select(tool == .area ? .window : .area))
                    return
                }
            }
            if paletteView == nil && mode == .areaOnly && !isDragging && !event.isARepeat {
                isWindowModeToggled.toggle()
                if isWindowModeToggled, let loc = currentPoint {
                    hoveredWindow = windowUnderCursor(at: loc)
                } else {
                    hoveredWindow = nil
                }
                syncLayers()
            }
        case 36, 76: // Return / Enter
            guard !pickingColor else { return }
            if isWindowSelectionActive, let hovered = hoveredWindow ?? currentPoint.flatMap({ windowUnderCursor(at: $0) }) {
                onCompleteWindow(hovered)
            } else if isDragging, let start = startPoint, let current = currentPoint {
                let rect = selectionRect(from: start, to: current)
                if rect.width > 5 && rect.height > 5 {
                    let scRect = ScreenCoordinateSpace.quartzRect(fromScreenLocal: rect, screenFrame: screen.frame)
                    isHidden = true
                    window?.alphaValue = 0
                    CATransaction.flush()
                    onCompleteRect(scRect)
                }
            } else if mode != .windowOnly {
                captureFullCurrentScreen()
            }
        case 3: // F: захватить весь текущий экран
            if mode != .windowOnly && !isDragging && !pickingColor {
                captureFullCurrentScreen()
            }
        case 123: // Left arrow
            nudgeCursor(dx: -step, dy: 0)
        case 124: // Right arrow
            nudgeCursor(dx: step, dy: 0)
        case 125: // Down arrow (AppKit origin bottom-left)
            nudgeCursor(dx: 0, dy: -step)
        case 126: // Up arrow
            nudgeCursor(dx: 0, dy: step)
        default:
            super.keyDown(with: event)
        }
    }

    private func nudgeCursor(dx: CGFloat, dy: CGFloat) {
        let base = currentPoint ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let next = clampedPoint(CGPoint(x: base.x + dx, y: base.y + dy))
        currentPoint = next
        if isWindowSelectionActive {
            hoveredWindow = windowUnderCursor(at: next)
        }
        syncLayers()
    }

    func captureFullCurrentScreen() {
        let scRect = ScreenCoordinateSpace.quartzRect(fromScreenLocal: bounds, screenFrame: screen.frame)
        isHidden = true
        window?.alphaValue = 0
        CATransaction.flush()
        onCompleteRect(scRect)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        updateModifierStates(from: event.modifierFlags)
    }

    override func mouseDown(with event: NSEvent) {
        let loc = clampedPoint(convert(event.locationInWindow, from: nil))
        guard !isOverPalette(loc) else { return }
        isShiftPressed = event.modifierFlags.contains(.shift)
        isOptionPressed = event.modifierFlags.contains(.option)

        if pickingColor && !hasSampler {
            requestSamplerIfNeeded()
            NSSound.beep()
            return
        }
        if isColorLoupeActive {
            let screenPoint = CGPoint(x: loc.x, y: bounds.height - loc.y)
            if let hex = sampler.getPixelHex(at: screenPoint, viewBounds: bounds) {
                ImageExporter.copyText(hex)
                SoundEffects.playTick()
                let callback = onColorPicked
                onCancel()
                callback?(hex)
                return
            }
        }

        guard !pickingColor else { return }
        if isWindowSelectionActive {
            isWindowPickClick = true
            startPoint = nil
            currentPoint = loc
            isDragging = false
            hoveredWindow = windowUnderCursor(at: loc)
            syncLayers()
            return
        }

        isWindowPickClick = false
        startPoint = loc
        currentPoint = loc
        isDragging = false
        syncLayers()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !pickingColor, startPoint != nil || isWindowPickClick else { return }
        let loc = clampedPoint(convert(event.locationInWindow, from: nil))
        if isWindowSelectionActive || isWindowPickClick {
            moveCursor(to: loc)
            return
        }
        currentPoint = loc
        if let start = startPoint, hypot(loc.x - start.x, loc.y - start.y) > 3 {
            isDragging = true
            hoveredWindow = nil
        }
        isShiftPressed = event.modifierFlags.contains(.shift)
        syncLayers()
    }

    override func mouseUp(with event: NSEvent) {
        guard !pickingColor, startPoint != nil || isWindowPickClick else { return }
        let loc = clampedPoint(convert(event.locationInWindow, from: nil))

        if isWindowSelectionActive || isWindowPickClick {
            isWindowPickClick = false
            if let hovered = hoveredWindow ?? windowUnderCursor(at: loc) {
                startPoint = nil
                currentPoint = nil
                onCompleteWindow(hovered)
                return
            }
            if !hasLoadedWindows {
                NSSound.beep()
                return
            }
            onCancel()
            return
        }

        if isDragging, let start = startPoint {
            let rect = selectionRect(from: start, to: loc)
            startPoint = nil
            currentPoint = nil
            isDragging = false

            if rect.width > 5 && rect.height > 5 {
                let scRect = ScreenCoordinateSpace.quartzRect(fromScreenLocal: rect, screenFrame: screen.frame)
                isHidden = true
                window?.alphaValue = 0
                CATransaction.flush()
                onCompleteRect(scRect)
                return
            }
        }

        startPoint = nil
        currentPoint = nil
        isDragging = false
        onCancel()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if window?.isKeyWindow == false {
            window?.makeKey()
        }
        window?.makeFirstResponder(self)
        isShiftPressed = event.modifierFlags.contains(.shift)
        isOptionPressed = event.modifierFlags.contains(.option)
        requestSamplerIfNeeded()
        moveCursor(to: clampedPoint(convert(event.locationInWindow, from: nil)))
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard !isDragging else { return }
        currentPoint = nil
        hoveredWindow = nil
        syncLayers()
    }

    override func mouseMoved(with event: NSEvent) {
        updateModifierStates(from: event.modifierFlags)
        moveCursor(to: clampedPoint(convert(event.locationInWindow, from: nil)))
    }

    private func startFlagsMonitoring() {
        stopFlagsMonitoring()
        guard mode != .windowOnly else { return }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleFlagsChanged(event)
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            Task { @MainActor [weak self] in
                self?.handleFlagsChanged(event)
            }
        }
    }

    private func stopFlagsMonitoring() {
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        guard !isHidden, (window?.alphaValue ?? 0) > 0 else { return }
        let mouseLoc = NSEvent.mouseLocation
        if NSMouseInRect(mouseLoc, screen.frame, false) {
            currentPoint = NSPoint(
                x: mouseLoc.x - screen.frame.origin.x,
                y: mouseLoc.y - screen.frame.origin.y
            )
        }
        updateModifierStates(from: event.modifierFlags)
    }

    private func updateModifierStates(from flags: NSEvent.ModifierFlags) {
        let shiftPressed = flags.contains(.shift)
        let optionPressed = flags.contains(.option)
        let shiftChanged = shiftPressed != isShiftPressed
        let optionChanged = optionPressed != isOptionPressed
        guard shiftChanged || optionChanged else { return }

        isShiftPressed = shiftPressed
        isOptionPressed = optionPressed

        if isDragging {
            if shiftChanged {
                syncLayers()
            }
            return
        }
        guard mode != .windowOnly else { return }
        if shiftChanged {
            if shiftPressed, let loc = currentPoint {
                hoveredWindow = windowUnderCursor(at: loc)
            } else {
                hoveredWindow = nil
            }
        }
        syncLayers()
    }

    private func moveCursor(to loc: CGPoint) {
        requestSamplerIfNeeded()

        if isWindowSelectionActive {
            let next = windowUnderCursor(at: loc)
            let same = next?.windowID == hoveredWindow?.windowID
            let crossedPalette = (currentPoint.map(isOverPalette) ?? false) != isOverPalette(loc)
            currentPoint = loc
            guard !same || crossedPalette else { return }
            hoveredWindow = next
            syncLayers()
            return
        }

        if let currentPoint, abs(currentPoint.x - loc.x) < 0.5, abs(currentPoint.y - loc.y) < 0.5 {
            return
        }
        currentPoint = loc
        syncLayers()
    }

    private func requestSamplerIfNeeded() {
        guard mode == .areaOnly, !hasSampler else { return }
        onNeedBackgroundSample?()
    }

    private func clampedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), bounds.width),
            y: min(max(0, point.y), bounds.height)
        )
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

    private static func frontToBackWindowOrder() -> [CGWindowID: Int] {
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

    private func windowUnderCursor(at loc: CGPoint) -> SCWindow? {
        let mouse = ScreenCoordinateSpace.quartzPoint(fromScreenLocal: loc, screenFrame: screen.frame)
        return visibleWindows.first { $0.frame.contains(mouse) }
    }

    private func selectionRect(from start: CGPoint, to current: CGPoint) -> CGRect {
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

    private func tipText() -> String {
        switch mode {
        case .windowOnly: return L("overlay.window_tip")
        case .areaOnly: return L("overlay.area_tip")
        case .recordingArea: return L("overlay.record_tip")
        }
    }

    private func syncLayers() {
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
