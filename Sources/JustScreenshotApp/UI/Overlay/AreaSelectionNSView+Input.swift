import Cocoa
import SwiftUI
import ScreenCaptureKit
import QuartzCore

extension AreaSelectionNSView {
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

    func nudgeCursor(dx: CGFloat, dy: CGFloat) {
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

    func startFlagsMonitoring() {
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

    func stopFlagsMonitoring() {
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
    }

    func handleFlagsChanged(_ event: NSEvent) {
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

    func updateModifierStates(from flags: NSEvent.ModifierFlags) {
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

    func moveCursor(to loc: CGPoint) {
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

    func requestSamplerIfNeeded() {
        guard mode == .areaOnly, !hasSampler else { return }
        onNeedBackgroundSample?()
    }

    func clampedPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(0, point.x), bounds.width),
            y: min(max(0, point.y), bounds.height)
        )
    }

}
