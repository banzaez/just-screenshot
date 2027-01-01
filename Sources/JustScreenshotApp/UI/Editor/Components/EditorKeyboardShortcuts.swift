import SwiftUI

/// Модификатор скрытых горячих клавиш редактора (Delete/Esc/⌘Z/⌘⇧Z/⌘D обрабатывает editorKeyHandler)
struct EditorKeyboardShortcutsModifier: ViewModifier {
    let onFit: () -> Void
    let onZoomIn: () -> Void
    let onZoomOut: () -> Void

    func body(content: Content) -> some View {
        content
            .background(
                Group {
                    Button("") { onFit() }.keyboardShortcut("0", modifiers: [.command])
                    Button("") { onZoomIn() }.keyboardShortcut("=", modifiers: [.command])
                    Button("") { onZoomOut() }.keyboardShortcut("-", modifiers: [.command])
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            )
    }
}

extension View {
    func editorKeyboardShortcuts(
        onFit: @escaping () -> Void,
        onZoomIn: @escaping () -> Void,
        onZoomOut: @escaping () -> Void
    ) -> some View {
        modifier(EditorKeyboardShortcutsModifier(
            onFit: onFit,
            onZoomIn: onZoomIn,
            onZoomOut: onZoomOut
        ))
    }
}
