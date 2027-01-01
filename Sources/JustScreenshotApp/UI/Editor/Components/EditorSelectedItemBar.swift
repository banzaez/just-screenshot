import SwiftUI
import AppKit

/// Контекстная панель выбранного элемента (с фиксированной высотой, чтобы не прыгал холст)
public struct EditorSelectedItemBar: View {
    public let item: AnnotationItem?
    public let activeTool: AnnotationTool
    public let isCropping: Bool
    public let canResetCrop: Bool
    public let onApplyCrop: () -> Void
    public let onCancelCrop: () -> Void
    public let onResetCrop: () -> Void
    public let focusTextField: Bool
    public let onTextChange: (String) -> Void
    public let onFontSizeChange: (CGFloat) -> Void
    public let onLineWidthChange: (CGFloat) -> Void
    public let onCounterChange: (Int) -> Void
    public let onSetAngle: (Double) -> Void
    public let onColorChange: (Color) -> Void
    public let onScaleChange: (Double) -> Void
    public let onDuplicate: () -> Void
    public let onDelete: () -> Void
    public let onDeselect: () -> Void
    public let onTextFocusConsumed: () -> Void
    
    @FocusState private var textFocused: Bool
    
    public init(
        item: AnnotationItem?,
        activeTool: AnnotationTool = .select,
        isCropping: Bool = false,
        canResetCrop: Bool = false,
        onApplyCrop: @escaping () -> Void = {},
        onCancelCrop: @escaping () -> Void = {},
        onResetCrop: @escaping () -> Void = {},
        focusTextField: Bool = false,
        onTextChange: @escaping (String) -> Void,
        onFontSizeChange: @escaping (CGFloat) -> Void,
        onLineWidthChange: @escaping (CGFloat) -> Void,
        onCounterChange: @escaping (Int) -> Void,
        onSetAngle: @escaping (Double) -> Void,
        onColorChange: @escaping (Color) -> Void,
        onScaleChange: @escaping (Double) -> Void = { _ in },
        onDuplicate: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onDeselect: @escaping () -> Void,
        onTextFocusConsumed: @escaping () -> Void = {}
    ) {
        self.item = item
        self.activeTool = activeTool
        self.isCropping = isCropping
        self.canResetCrop = canResetCrop
        self.onApplyCrop = onApplyCrop
        self.onCancelCrop = onCancelCrop
        self.onResetCrop = onResetCrop
        self.focusTextField = focusTextField
        self.onTextChange = onTextChange
        self.onFontSizeChange = onFontSizeChange
        self.onLineWidthChange = onLineWidthChange
        self.onCounterChange = onCounterChange
        self.onSetAngle = onSetAngle
        self.onColorChange = onColorChange
        self.onScaleChange = onScaleChange
        self.onDuplicate = onDuplicate
        self.onDelete = onDelete
        self.onDeselect = onDeselect
        self.onTextFocusConsumed = onTextFocusConsumed
    }
    
    public var body: some View {
        SelectedAnnotationBarControls.BarChrome(isActive: item != nil || isCropping) {
            if isCropping {
                HStack(spacing: 12) {
                    SelectedAnnotationBarControls.TitleLabel(
                        title: L("editor.tool.crop"),
                        systemImage: "crop"
                    )
                    
                    Divider().frame(height: 20)
                    
                    Button {
                        onApplyCrop()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "checkmark")
                            Text(L("editor.crop_apply"))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: [])
                    
                    Button {
                        onCancelCrop()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "xmark")
                            Text(L("alert.cancel"))
                        }
                        .font(.system(size: 12))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])

                    if canResetCrop {
                        Button {
                            onResetCrop()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.counterclockwise")
                                Text(L("editor.crop_reset"))
                            }
                            .font(.system(size: 12))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
            } else if let item = item {
                HStack(spacing: 10) {
                    SelectedAnnotationBarControls.TitleLabel(
                        title: item.tool.localizedTitle,
                        systemImage: item.tool.iconName
                    )
                    
                    Divider().frame(height: 20)
                        
                        if item.tool == .text {
                            TextField(L("editor.selected.text_field"), text: Binding(get: { item.text }, set: { onTextChange($0) }))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 180)
                                .focused($textFocused)
                            SelectedAnnotationBarControls.FontSizeControls(
                                fontSize: item.fontSize,
                                onSmaller: { onFontSizeChange(max(10, item.fontSize - 2)) },
                                onLarger: { onFontSizeChange(min(96, item.fontSize + 2)) }
                            )
                        }
                        
                        if item.tool == .counter {
                            EditorIconButton("minus", title: L("editor.selected.num_minus")) { onCounterChange(max(1, item.counterNumber - 1)) }
                            Text(L("editor.counter_badge", item.counterNumber)).font(.callout.monospacedDigit()).frame(width: 44)
                            EditorIconButton("plus", title: L("editor.selected.num_plus")) { onCounterChange(item.counterNumber + 1) }
                            Divider().frame(height: 20)
                            SelectedAnnotationBarControls.FontSizeControls(
                                fontSize: item.counterFontSize,
                                onSmaller: {
                                    let step: CGFloat = item.counterFontSize <= 12 ? 1 : 2
                                    onFontSizeChange(max(6, item.counterFontSize - step))
                                },
                                onLarger: {
                                    let step: CGFloat = item.counterFontSize < 12 ? 1 : 2
                                    onFontSizeChange(min(96, item.counterFontSize + step))
                                }
                            )
                        }
                        
                        if item.tool == .magnifier {
                            Text(L("editor.selected.zoom"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Slider(
                                value: Binding(
                                    get: { item.scaleFactor > 0 ? item.scaleFactor : 2.0 },
                                    set: { onScaleChange($0) }
                                ),
                                in: 1.5...4.0,
                                step: 0.5
                            )
                            .frame(width: 110)
                            Text(AnnotationFormatting.zoomLabel(item.scaleFactor > 0 ? item.scaleFactor : 2.0))
                                .font(.callout.monospacedDigit())
                                .frame(width: 40)
                        }
                        
                        if item.tool != .blur && item.tool != .magnifier && item.tool != .spotlight {
                            ColorDropdown(selection: Binding(get: { item.color }, set: { onColorChange($0) }))
                        }
                        
                        if item.tool != .text && item.tool != .counter && item.tool != .blur && item.tool != .magnifier && item.tool != .spotlight {
                            WidthDropdown(selection: Binding(get: { item.lineWidth }, set: { onLineWidthChange($0) }))
                        }
                        
                        if item.supportsRotation {
                            Divider().frame(height: 20)
                            SelectedAnnotationBarControls.RotationControls(
                                angle: item.displayAngle,
                                onSetAngle: onSetAngle
                            )
                        }
                        
                        Divider().frame(height: 20)
                        
                        SelectedAnnotationBarControls.ActionButtons(
                            onDuplicate: onDuplicate,
                            onDelete: onDelete,
                            onDeselect: onDeselect
                        )
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
            } else {
                SelectedAnnotationBarControls.EmptyHint(tool: activeTool)
            }
        }
        .onChange(of: focusTextField) { _, needsFocus in
            guard needsFocus, item?.tool == .text else { return }
            textFocused = true
            onTextFocusConsumed()
        }
        .onChange(of: item?.id) { _, _ in
            if focusTextField, item?.tool == .text {
                textFocused = true
                onTextFocusConsumed()
            }
        }
    }
}
