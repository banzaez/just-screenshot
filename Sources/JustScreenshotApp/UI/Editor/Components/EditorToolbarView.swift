import SwiftUI
import AppKit

/// Верхний тулбар: сгруппированные инструменты, цвет/толщина, масштаб, undo
public struct EditorToolbarView: View {
    @Binding public var selectedTool: AnnotationTool
    @Binding public var selectedColor: Color
    @Binding public var lineWidth: CGFloat
    
    public let zoomPercent: Int
    public let isFitMode: Bool
    public let showStyleControls: Bool
    public let isAutoRedacting: Bool
    public let isRecognizingOCR: Bool
    public let canUndo: Bool
    public let canRedo: Bool
    public let onUndo: () -> Void
    public let onRedo: () -> Void
    public let onZoomIn: () -> Void
    public let onZoomOut: () -> Void
    public let onFit: () -> Void
    public let onActualSize: () -> Void
    public let onAutoRedact: () -> Void
    public let onCopyOCR: () -> Void
    
    public init(
        selectedTool: Binding<AnnotationTool>,
        selectedColor: Binding<Color>,
        lineWidth: Binding<CGFloat>,
        zoomPercent: Int,
        isFitMode: Bool,
        showStyleControls: Bool = true,
        isAutoRedacting: Bool = false,
        isRecognizingOCR: Bool = false,
        canUndo: Bool,
        canRedo: Bool,
        onUndo: @escaping () -> Void,
        onRedo: @escaping () -> Void,
        onZoomIn: @escaping () -> Void,
        onZoomOut: @escaping () -> Void,
        onFit: @escaping () -> Void,
        onActualSize: @escaping () -> Void,
        onAutoRedact: @escaping () -> Void,
        onCopyOCR: @escaping () -> Void = {}
    ) {
        self._selectedTool = selectedTool
        self._selectedColor = selectedColor
        self._lineWidth = lineWidth
        self.zoomPercent = zoomPercent
        self.isFitMode = isFitMode
        self.showStyleControls = showStyleControls
        self.isAutoRedacting = isAutoRedacting
        self.isRecognizingOCR = isRecognizingOCR
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.onUndo = onUndo
        self.onRedo = onRedo
        self.onZoomIn = onZoomIn
        self.onZoomOut = onZoomOut
        self.onFit = onFit
        self.onActualSize = onActualSize
        self.onAutoRedact = onAutoRedact
        self.onCopyOCR = onCopyOCR
    }
    
    public var body: some View {
        HStack(spacing: 4) {
            // Отступ под кнопки окна macOS ("светофор")
            Spacer()
                .frame(width: 66)
            
            toolGroup(AnnotationTool.selectGroup)
            Divider().frame(height: 18)
            toolGroup(AnnotationTool.shapesGroup)
            Divider().frame(height: 18)
            toolGroup(AnnotationTool.annotateGroup)
            Divider().frame(height: 18)
            toolGroup(AnnotationTool.redactGroup)
            
            if showStyleControls {
                styleCapsule.fixedSize()
            }
            
            ViewThatFits(in: .horizontal) {
                zoomCapsule.fixedSize()
                Menu {
                    Button(L("editor.zoom_in"), action: onZoomIn)
                    Button(L("editor.zoom_out"), action: onZoomOut)
                    Button(L("editor.fit_window"), action: onFit)
                    Button(L("editor.actual_size"), action: onActualSize)
                } label: {
                    Text("\(zoomPercent)%").monospacedDigit()
                }
                .fixedSize()
            }
            
            Spacer(minLength: 4)
            
            historyCapsule
        }
    }
    
    // MARK: - Groups
    
    private func toolGroup(_ tools: [AnnotationTool]) -> some View {
        HStack(spacing: 2) {
            ForEach(tools) { tool in
                EditorIconButton(
                    tool.iconName,
                    title: tool.localizedTitle,
                    isActive: selectedTool == tool,
                    width: 26
                ) {
                    selectedTool = tool
                }
            }
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 2)
    }
    
    private var styleCapsule: some View {
        HStack(spacing: 4) {
            ColorDropdown(selection: $selectedColor)
            WidthDropdown(selection: $lineWidth)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)

    }
    
    private var zoomCapsule: some View {
        HStack(spacing: 2) {
            EditorIconButton("minus.magnifyingglass", title: L("editor.zoom_out"), width: 25, action: onZoomOut)
            Button(action: onActualSize) {
                Text("\(zoomPercent)%")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 24)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(L("editor.actual_size"))
            .accessibilityLabel(L("editor.actual_size"))
            EditorIconButton("plus.magnifyingglass", title: L("editor.zoom_in"), width: 25, action: onZoomIn)
            EditorIconButton(
                "arrow.up.left.and.arrow.down.right",
                title: L("editor.fit_window"),
                isActive: isFitMode,
                width: 25,
                action: onFit
            )
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 2)
    }
    
    private var historyCapsule: some View {
        HStack(spacing: 2) {
            if isRecognizingOCR {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 26, height: 24)
            } else {
                EditorIconButton("text.viewfinder", title: L("hud.ocr_button"), width: 26, action: onCopyOCR)
            }
            if isAutoRedacting {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 26, height: 24)
            } else {
                EditorIconButton("checkmark.shield", title: L("editor.auto_redact"), width: 26, action: onAutoRedact)
            }
            Divider()
                .frame(height: 16)
                .padding(.horizontal, 2)
            EditorIconButton("arrow.uturn.backward", title: L("editor.undo"), width: 26, action: onUndo)
                .opacity(canUndo ? 1 : 0.35)
                .disabled(!canUndo)
            EditorIconButton("arrow.uturn.forward", title: L("editor.redo"), width: 26, action: onRedo)
                .opacity(canRedo ? 1 : 0.35)
                .disabled(!canRedo)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 2)
    }
}
