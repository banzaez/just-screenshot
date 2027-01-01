import SwiftUI
import AppKit
import Carbon

/// Единый keyDown-монитор: Delete / Escape / физические шорткаты инструментов, привязанный строго к окну владельца
public struct EditorKeyHandlerModifier: ViewModifier {
    let onDelete: () -> Void
    let onEscape: (() -> Bool)?
    let onSelectTool: ((AnnotationTool) -> Void)?
    let onCopy: (() -> Void)?
    let onUndo: (() -> Void)?
    let onRedo: (() -> Void)?
    let onDuplicate: (() -> Void)?

    @State private var monitor: Any?
    @State private var ownerWindowBox = WeakWindowBox()

    public init(
        onDelete: @escaping () -> Void,
        onEscape: (() -> Bool)? = nil,
        onSelectTool: ((AnnotationTool) -> Void)? = nil,
        onCopy: (() -> Void)? = nil,
        onUndo: (() -> Void)? = nil,
        onRedo: (() -> Void)? = nil,
        onDuplicate: (() -> Void)? = nil
    ) {
        self.onDelete = onDelete
        self.onEscape = onEscape
        self.onSelectTool = onSelectTool
        self.onCopy = onCopy
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onDuplicate = onDuplicate
    }

    public func body(content: Content) -> some View {
        content
            .background(WindowCaptureView(box: ownerWindowBox))
            .onAppear { setupMonitor() }
            .onDisappear { removeMonitor() }
    }

    private func setupMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let owner = ownerWindowBox.window,
                  event.window === owner,
                  NSApp.keyWindow === owner,
                  owner.attachedSheet == nil else {
                return event
            }

            if let responder = owner.firstResponder,
               responder is NSText || responder is NSTextView || responder is NSTextField {
                return event
            }

            let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])

            let isDeleteKey = Int(event.keyCode) == kVK_Delete || Int(event.keyCode) == kVK_ForwardDelete
            if isDeleteKey && mods.isEmpty {
                DispatchQueue.main.async { onDelete() }
                return nil
            }

            if Int(event.keyCode) == kVK_Escape && mods.isEmpty, let onEscape {
                let handled = MainActor.assumeIsolated { onEscape() }
                return handled ? nil : event
            }

            if mods == .command, let onCopy, Int(event.keyCode) == kVK_ANSI_C {
                DispatchQueue.main.async { onCopy() }
                return nil
            }

            if mods == .command, let onUndo, Int(event.keyCode) == kVK_ANSI_Z {
                DispatchQueue.main.async { onUndo() }
                return nil
            }

            if mods == [.command, .shift], let onRedo, Int(event.keyCode) == kVK_ANSI_Z {
                DispatchQueue.main.async { onRedo() }
                return nil
            }

            if mods == .command, let onDuplicate, Int(event.keyCode) == kVK_ANSI_D {
                DispatchQueue.main.async { onDuplicate() }
                return nil
            }

            if mods.isEmpty, let onSelectTool, let tool = Self.tool(for: Int(event.keyCode)) {
                DispatchQueue.main.async { onSelectTool(tool) }
                return nil
            }

            return event
        }
    }

    private static func tool(for keyCode: Int) -> AnnotationTool? {
        switch keyCode {
        case kVK_ANSI_V: return .select
        case kVK_ANSI_A: return .arrow
        case kVK_ANSI_L: return .line
        case kVK_ANSI_P: return .pen
        case kVK_ANSI_R: return .rectangle
        case kVK_ANSI_U: return .roundedRect
        case kVK_ANSI_O: return .ellipse
        case kVK_ANSI_T: return .text
        case kVK_ANSI_C: return .counter
        case kVK_ANSI_B: return .blur
        case kVK_ANSI_H: return .highlighter
        case kVK_ANSI_M: return .magnifier
        default: return nil
        }
    }

    private func removeMonitor() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        ownerWindowBox.window = nil
    }
}

private final class WeakWindowBox {
    weak var window: NSWindow?
}

private struct WindowCaptureView: NSViewRepresentable {
    let box: WeakWindowBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { [weak view] in
            if let window = view?.window, box.window !== window {
                box.window = window
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let window = nsView.window, box.window !== window {
            DispatchQueue.main.async {
                box.window = window
            }
        }
    }
}

public extension View {
    func editorKeyHandler(
        onDelete: @escaping () -> Void,
        onEscape: (() -> Bool)? = nil,
        onSelectTool: ((AnnotationTool) -> Void)? = nil,
        onCopy: (() -> Void)? = nil,
        onUndo: (() -> Void)? = nil,
        onRedo: (() -> Void)? = nil,
        onDuplicate: (() -> Void)? = nil
    ) -> some View {
        modifier(EditorKeyHandlerModifier(
            onDelete: onDelete,
            onEscape: onEscape,
            onSelectTool: onSelectTool,
            onCopy: onCopy,
            onUndo: onUndo,
            onRedo: onRedo,
            onDuplicate: onDuplicate
        ))
    }
}
