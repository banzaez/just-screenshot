import SwiftUI
import AppKit

/// Компактная нижняя панель: фон + действия
public struct EditorBottomBarView: View {
    @Binding public var showBackdrop: Bool
    @Binding public var backdropPreset: BackdropPreset
    @Binding public var backdropPadding: CGFloat
    @Binding public var backdropCornerRadius: CGFloat
    @Binding public var backdropShadowRadius: CGFloat
    @Binding public var addShadow: Bool
    @Binding public var showWindowFrame: Bool
    @Binding public var exportFormat: AppSettings.ExportImageFormat
    @Binding public var exportAt1x: Bool
    @Binding public var justCopied: Bool
    
    public let onClose: () -> Void
    public let onDelete: () -> Void
    public let onCopy: () -> Void
    public let onSaveToHistory: () -> Void
    public let onSave: () -> Void
    
    @State private var justSavedToHistory: Bool = false
    @State private var justSavedTask: Task<Void, Never>?
    @State private var showAdjustPopover: Bool = false
    @State private var confirmDelete: Bool = false
    
    public init(
        showBackdrop: Binding<Bool>,
        backdropPreset: Binding<BackdropPreset>,
        backdropPadding: Binding<CGFloat>,
        backdropCornerRadius: Binding<CGFloat>,
        backdropShadowRadius: Binding<CGFloat>,
        addShadow: Binding<Bool>,
        showWindowFrame: Binding<Bool> = .constant(false),
        exportFormat: Binding<AppSettings.ExportImageFormat> = .constant(.png),
        exportAt1x: Binding<Bool> = .constant(false),
        justCopied: Binding<Bool> = .constant(false),
        onClose: @escaping () -> Void,
        onDelete: @escaping () -> Void = {},
        onCopy: @escaping () -> Void,
        onSaveToHistory: @escaping () -> Void,
        onSave: @escaping () -> Void
    ) {
        self._showBackdrop = showBackdrop
        self._backdropPreset = backdropPreset
        self._backdropPadding = backdropPadding
        self._backdropCornerRadius = backdropCornerRadius
        self._backdropShadowRadius = backdropShadowRadius
        self._addShadow = addShadow
        self._showWindowFrame = showWindowFrame
        self._exportFormat = exportFormat
        self._exportAt1x = exportAt1x
        self._justCopied = justCopied
        self.onClose = onClose
        self.onDelete = onDelete
        self.onCopy = onCopy
        self.onSaveToHistory = onSaveToHistory
        self.onSave = onSave
    }
    
    public var body: some View {
        HStack(spacing: 10) {
            backdropCapsule
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                actionsCapsule(labeled: true)
                actionsCapsule(labeled: false)
            }
        }
        .confirmationDialog(
            L("delete_confirm.title"),
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(L("history.delete_button"), role: .destructive, action: onDelete)
            Button(L("alert.cancel"), role: .cancel) {}
        } message: {
            Text(L("delete_confirm.message"))
        }
        .onDisappear {
            justSavedTask?.cancel()
            justSavedToHistory = false
        }
    }
    
    // MARK: - Backdrop
    
    private var backdropCapsule: some View {
        HStack(spacing: 6) {
            EditorActionIconButton(
                icon: "rectangle.on.rectangle.angled",
                style: showBackdrop ? .selected : .secondary,
                tooltip: L("editor.backdrop")
            ) {
                showBackdrop.toggle()
            }
            
            EditorActionIconButton(
                icon: "macwindow",
                style: showWindowFrame ? .selected : .secondary,
                tooltip: L("editor.window_frame")
            ) {
                showWindowFrame.toggle()
            }
            
            if showBackdrop {
                Divider()
                    .frame(height: 18)
                    .padding(.horizontal, 2)
                
                HStack(spacing: 8) {
                    ForEach(BackdropPreset.allCases) { preset in
                        Button {
                            backdropPreset = preset
                        } label: {
                            Circle()
                                .fill(preset.gradient)
                                .frame(width: 18, height: 18)
                                .overlay(
                                    Circle()
                                        .strokeBorder(backdropPreset == preset ? StudioStyle.highlight : Color.primary.opacity(0.16),
                                                      lineWidth: backdropPreset == preset ? 2 : 0.5)
                                        .padding(backdropPreset == preset ? -3 : 0)
                                )
                        }
                        .buttonStyle(.plain)
                        .help(preset.localizedTitle)
                        .accessibilityLabel(preset.localizedTitle)
                        .accessibilityAddTraits(backdropPreset == preset ? .isSelected : [])
                    }
                }
                
                EditorActionIconButton(
                    icon: "slider.horizontal.3",
                    style: showAdjustPopover ? .selected : .secondary,
                    tooltip: L("editor.padding")
                ) {
                    showAdjustPopover.toggle()
                }
                .popover(isPresented: $showAdjustPopover, arrowEdge: .top) {
                    adjustPopover
                }
                
                EditorActionIconButton(
                    icon: "shadow",
                    style: addShadow ? .selected : .secondary,
                    tooltip: L("editor.shadow_help")
                ) {
                    addShadow.toggle()
                }
            }
        }
        .padding(5)
        .animation(.easeInOut(duration: 0.18), value: showBackdrop)
    }
    
    private var adjustPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            adjustRow(
                icon: "arrow.up.left.and.arrow.down.right",
                title: L("editor.padding"),
                value: $backdropPadding,
                range: 16...120,
                step: 2
            )
            adjustRow(
                icon: "square.dashed",
                title: L("editor.corners"),
                value: $backdropCornerRadius,
                range: 0...32,
                step: 2
            )
            if addShadow {
                adjustRow(
                    icon: "circle.lefthalf.striped.horizontal",
                    title: L("editor.shadow"),
                    value: $backdropShadowRadius,
                    range: 4...60,
                    step: 4
                )
            }
        }
        .padding(14)
        .frame(width: 240)
    }
    
    private func adjustRow(
        icon: String,
        title: String,
        value: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        step: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                Text("\(Int(value.wrappedValue)) \(L("editor.unit_px"))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range, step: step)
                .controlSize(.small)
        }
    }
    
    // MARK: - Actions
    
    private func actionsCapsule(labeled: Bool) -> some View {
        HStack(spacing: 6) {
            // 1. Удалить (из истории и закрыть)
            EditorActionIconButton(
                icon: "trash",
                style: .destructive,
                tooltip: L("history.delete_button"),
                action: { confirmDelete = true }
            )
            
            // 2. Закрыть окно редактора
            EditorActionIconButton(
                icon: "xmark",
                style: .secondary,
                tooltip: L("editor.close"),
                action: onClose
            )
            .keyboardShortcut("w", modifiers: [.command])
            
            Divider()
                .frame(height: 18)
                .padding(.horizontal, 2)
            
            // 3. Копировать в буфер обмена (с визуальным откликом)
            EditorActionIconButton(
                icon: justCopied ? "checkmark" : "doc.on.doc",
                style: justCopied ? .success : .secondary,
                title: labeled ? L("editor.copy") : nil,
                tooltip: justCopied ? L("hud.copied") : L("editor.copy"),
                action: onCopy
            )
            .keyboardShortcut("c", modifiers: [.command, .shift])
            
            // 4. Сохранить в историю приложения
            EditorActionIconButton(
                icon: justSavedToHistory ? "checkmark.circle.fill" : "clock.arrow.circlepath",
                style: justSavedToHistory ? .success : .secondary,
                title: labeled ? L("editor.to_history") : nil,
                tooltip: L("editor.save_history_help")
            ) {
                onSaveToHistory()
                justSavedTask?.cancel()
                withAnimation(.easeInOut(duration: 0.2)) { justSavedToHistory = true }
                justSavedTask = Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_600_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { justSavedToHistory = false }
                }
            }
            .keyboardShortcut("s", modifiers: [.command])
            
            // 5. Сохранить как… с быстрым выбором формата (PNG / JPEG / WebP)
            HStack(spacing: 0) {
                Button(action: onSave) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 13, weight: .semibold))
                        if labeled {
                            Text(L("hud.save_as"))
                                .font(.system(size: 12, weight: .medium))
                                .fixedSize()
                        }
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .frame(minWidth: 34, minHeight: 30)
                    .foregroundStyle(.white)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("e", modifiers: [.command])
                .help(L("editor.export_help"))
                .accessibilityLabel(L("editor.export_help"))

                Rectangle()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 1, height: 18)

                Menu {
                    ForEach(AppSettings.ExportImageFormat.allCases) { fmt in
                        Button {
                            exportFormat = fmt
                        } label: {
                            if exportFormat == fmt {
                                Label(fmt.displayName, systemImage: "checkmark")
                            } else {
                                Text(fmt.displayName)
                            }
                        }
                    }
                    Divider()
                    Section(L("editor.export_scale")) {
                        Button {
                            exportAt1x = false
                        } label: {
                            if !exportAt1x {
                                Label(L("editor.scale_retina"), systemImage: "checkmark")
                            } else {
                                Text(L("editor.scale_retina"))
                            }
                        }
                        Button {
                            exportAt1x = true
                        } label: {
                            if exportAt1x {
                                Label(L("editor.scale_standard"), systemImage: "checkmark")
                            } else {
                                Text(L("editor.scale_standard"))
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text(exportAt1x ? "\(exportFormat.displayName) · 1×" : exportFormat.displayName)
                            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                            .lineLimit(1)
                            .fixedSize()
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .padding(.horizontal, 7)
                    .frame(minHeight: 30)
                    .foregroundStyle(.white)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("video_editor.export_format"))
                .accessibilityLabel(L("video_editor.export_format"))
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioStyle.action)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8)
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .fixedSize()
        }
        .padding(5)
    }
    

}

private struct EditorActionIconButton: View {
    enum Style {
        case primary
        case selected
        case secondary
        case destructive
        case success
    }
    
    let icon: String
    let style: Style
    var title: String? = nil
    let tooltip: String
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                if let title {
                    Text(title).font(.system(size: 12, weight: .medium)).fixedSize()
                }
            }
                .padding(.horizontal, title == nil ? 0 : 10)
                .frame(minWidth: 36, minHeight: 30)
                .foregroundStyle(foregroundColor)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(backgroundStyle)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(borderColor, lineWidth: 0.8)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .brightness(isHovered && style == .primary ? 0.06 : 0)
        .accessibilityAddTraits(style == .selected ? .isSelected : [])
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
    
    private var foregroundColor: Color {
        switch style {
        case .primary, .success:
            return .white
        case .selected:
            return StudioStyle.highlight
        case .destructive:
            return isHovered ? .white : .secondary
        case .secondary:
            return .primary.opacity(0.9)
        }
    }
    
    private var backgroundStyle: AnyShapeStyle {
        switch style {
        case .primary:
            return AnyShapeStyle(StudioStyle.action)
        case .selected:
            return AnyShapeStyle(StudioStyle.selection)
        case .success:
            return AnyShapeStyle(Color(red: 0.08, green: 0.5, blue: 0.33))
        case .destructive:
            return AnyShapeStyle(isHovered ? Color.red.opacity(0.85) : Color.clear)
        case .secondary:
            return AnyShapeStyle(isHovered ? Color.primary.opacity(0.12) : (title == nil ? Color.clear : StudioStyle.field))
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary, .success:
            return Color.white.opacity(0.18)
        case .destructive:
            return .clear
        case .selected:
            return StudioStyle.highlight.opacity(0.2)
        case .secondary:
            return Color.primary.opacity(isHovered ? 0.16 : 0)
        }
    }
}
