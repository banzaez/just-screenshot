import SwiftUI

/// Иконочная кнопка с полной областью нажатия
public struct EditorIconButton: View {
    let systemName: String
    var title: String? = nil
    var isActive: Bool = false
    var width: CGFloat = 36
    @State private var hovered = false
    let action: () -> Void
    
    public init(_ systemName: String, title: String? = nil, isActive: Bool = false, width: CGFloat = 36, action: @escaping () -> Void) {
        self.systemName = systemName
        self.title = title
        self.isActive = isActive
        self.width = width
        self.action = action
    }
    
    public var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .frame(width: width, height: 30)
                .foregroundStyle(isActive ? StudioStyle.highlight : Color.primary.opacity(hovered ? 1 : 0.82))
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? StudioStyle.selection : (hovered ? StudioStyle.field : Color.clear))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(title ?? "")
        .accessibilityLabel(title ?? systemName)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
