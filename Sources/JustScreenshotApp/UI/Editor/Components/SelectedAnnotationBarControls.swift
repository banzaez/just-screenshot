import SwiftUI

/// Общие куски контекстной панели выбранной аннотации (image + video)
enum SelectedAnnotationBarControls {
    
    static let barHeight: CGFloat = 42
    
    struct EmptyHint: View {
        let tool: AnnotationTool
        @State private var showShortcuts = false

        var body: some View {
            HStack(spacing: 10) {
                Label(tool.localizedTitle, systemImage: tool.iconName)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudioStyle.highlight)
                Spacer()
                Label(L("editor.selected.empty_hint"), systemImage: "clock.arrow.circlepath")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Divider().frame(height: 14)
                Button { showShortcuts.toggle() } label: {
                    Image(systemName: "keyboard")
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("settings.tab.hotkeys"))
                .accessibilityLabel(L("settings.tab.hotkeys"))
                .popover(isPresented: $showShortcuts) {
                    Text(L("editor.selected.shortcuts_hint"))
                        .font(.callout)
                        .padding(14)
                }
            }
            .padding(.horizontal, 18)
        }
    }

    struct TitleLabel: View {
        let title: String
        let systemImage: String
        
        var body: some View {
            Label(title, systemImage: systemImage)
                .font(.callout.bold())
                .foregroundStyle(Color.accentColor)
        }
    }
    
    struct FontSizeControls: View {
        let fontSize: CGFloat
        let onSmaller: () -> Void
        let onLarger: () -> Void
        
        var body: some View {
            HStack(spacing: 10) {
                EditorIconButton("textformat.size.smaller", title: L("editor.selected.font_smaller"), action: onSmaller)
                Text("\(Int(fontSize))")
                    .font(.callout.monospacedDigit())
                    .frame(width: 28)
                EditorIconButton("textformat.size.larger", title: L("editor.selected.font_larger"), action: onLarger)
            }
        }
    }
    
    struct RotationControls: View {
        let angle: Double
        let onSetAngle: (Double) -> Void
        
        var body: some View {
            HStack(spacing: 10) {
                EditorIconButton("rotate.left", title: L("editor.selected.rotate_left")) {
                    onSetAngle(angle - 15)
                }
                Slider(
                    value: Binding(get: { angle }, set: { onSetAngle($0) }),
                    in: -180...180
                )
                .frame(width: 110)
                EditorIconButton("rotate.right", title: L("editor.selected.rotate_right")) {
                    onSetAngle(angle + 15)
                }
                Text("\(Int(angle.rounded()))°")
                    .font(.callout.monospacedDigit())
                    .frame(width: 40)
                EditorIconButton("arrow.counterclockwise", title: L("editor.selected.reset_angle")) {
                    onSetAngle(0)
                }
            }
        }
    }
    
    struct ActionButtons: View {
        let onDuplicate: () -> Void
        let onDelete: () -> Void
        let onDeselect: () -> Void
        
        var body: some View {
            HStack(spacing: 10) {
                EditorIconButton("plus.square.on.square", title: L("editor.selected.duplicate"), action: onDuplicate)
                EditorIconButton("trash", title: L("editor.selected.delete"), action: onDelete)
                EditorIconButton("xmark", title: L("editor.selected.deselect"), action: onDeselect)
            }
        }
    }
    
    struct BarChrome<Content: View>: View {
        let isActive: Bool
        @ViewBuilder var content: () -> Content
        
        var body: some View {
            HStack(spacing: 0) {
                content()
            }
            .frame(height: barHeight)
            .frame(maxWidth: .infinity)
            .background(
                isActive
                    ? StudioStyle.selection.opacity(0.7)
                    : StudioStyle.inset
            )
            .animation(.easeInOut(duration: 0.15), value: isActive)
        }
    }
}
