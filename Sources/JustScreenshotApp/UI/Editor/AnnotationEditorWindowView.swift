import SwiftUI
import AppKit

/// Главное окно редактора аннотаций: адаптивное вписывание, undo/redo, фон и ленивое размытие
public struct AnnotationEditorWindowView: View {
    @Bindable public var model: AnnotationEditorModel
    @Bindable private var settings = AppSettings.shared
    public let onSave: (NSImage, NSImage) -> Void
    public let onSaveToHistory: ((NSImage) -> Void)?
    public let onImageSizeChange: ((CGSize) -> Void)?
    public let onDelete: () -> Void
    public let onClose: () -> Void

    @State private var fitMode: Bool = true
    @State private var manualZoom: CGFloat = 1.0
    @State private var fitScale: CGFloat = 1.0
    @State private var blurredImage: NSImage?
    @State private var justCopied: Bool = false
    @State private var justCopiedTask: Task<Void, Never>?
    @State private var isAutoRedacting: Bool = false
    @State private var isRecognizingOCR: Bool = false
    @State private var autoRedactTask: Task<Void, Never>?
    @State private var ocrTask: Task<Void, Never>?
    @State private var lastMagnification: CGFloat = 1.0
    @State private var exportAt1x: Bool = EditorPreferences.exportAt1x
    @State private var editorToast: (text: String, icon: String)?
    @State private var editorToastTask: Task<Void, Never>?

    public init(
        model: AnnotationEditorModel,
        onSave: @escaping (NSImage, NSImage) -> Void,
        onSaveToHistory: ((NSImage) -> Void)? = nil,
        onImageSizeChange: ((CGSize) -> Void)? = nil,
        onDelete: @escaping () -> Void = {},
        onClose: @escaping () -> Void
    ) {
        self.model = model
        self.onSave = onSave
        self.onSaveToHistory = onSaveToHistory
        self.onImageSizeChange = onImageSizeChange
        self.onDelete = onDelete
        self.onClose = onClose
    }

    private var zoom: CGFloat { fitMode ? fitScale : manualZoom }
    private var isCropMode: Bool { model.selectedTool == .crop }
    private var displayImage: NSImage { isCropMode ? model.capturedItem.image : model.currentBaseImage }
    private var imgSize: CGSize { displayImage.size }
    private var extraPad: CGFloat { model.showBackdrop ? model.backdropPadding : 0 }

    private var needsBlurredImage: Bool {
        model.selectedTool == .blur || model.items.contains(where: { $0.tool == .blur })
    }

    private var blurTaskKey: String {
        "\(model.imageRevision)-\(needsBlurredImage)"
    }

    private func computeFit(for size: CGSize) -> CGFloat {
        let margin: CGFloat = 52
        let w = max(size.width - margin, 80)
        let h = max(size.height - margin, 80)
        let contentW = imgSize.width + extraPad * 2
        let contentH = imgSize.height + (model.showWindowFrame ? WindowTitlebarSpec.height : 0) + extraPad * 2
        guard contentW > 0, contentH > 0 else { return 1 }
        return max(0.05, min(w / contentW, h / contentH, 4.0))
    }

    private func setZoom(_ value: CGFloat) {
        manualZoom = min(max(value, 0.1), 4.0)
        fitMode = false
    }

    private func showEditorToast(_ text: String, icon: String) {
        editorToastTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            editorToast = (text: text, icon: icon)
        }
        editorToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                editorToast = nil
            }
        }
    }

    private func autoRedactSensitiveData() {
        guard !isAutoRedacting else { return }
        let targetImage = model.currentBaseImage
        let targetRevision = model.imageRevision
        isAutoRedacting = true
        autoRedactTask?.cancel()
        autoRedactTask = Task { @MainActor in
            defer { isAutoRedacting = false }
            let regions = await TextRecognizer.findSensitiveRegions(in: targetImage)
            guard !Task.isCancelled, model.imageRevision == targetRevision else { return }
            guard !regions.isEmpty else {
                showEditorToast(L("editor.auto_redact_none"), icon: "eye.slash")
                return
            }

            model.commitItemsMutation { list in
                for rect in regions {
                    list.append(AnnotationItem(
                        tool: .blur,
                        startPoint: CGPoint(x: rect.minX, y: rect.minY),
                        endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                    ))
                }
            }
            showEditorToast(L("editor.auto_redact_done", regions.count), icon: "checkmark.shield.fill")
        }
    }

    private func copyOCRFromEditor() {
        guard !isRecognizingOCR else { return }
        let targetImage = model.currentBaseImage
        isRecognizingOCR = true
        ocrTask?.cancel()
        ocrTask = Task { @MainActor in
            defer { isRecognizingOCR = false }
            let text = await TextRecognizer.recognize(in: targetImage)
            guard !Task.isCancelled else { return }
            if text.isEmpty {
                showEditorToast(L("hud.ocr_not_found"), icon: "text.viewfinder")
            } else {
                ImageExporter.copyText(text)
                showEditorToast(L("hud.ocr_copied", text.count), icon: "checkmark.circle.fill")
            }
        }
    }

    private var topToolbar: some View {
        EditorToolbarView(
            selectedTool: Binding(
                get: { model.selectedTool },
                set: { model.selectTool($0) }
            ),
            selectedColor: $model.selectedColor,
            lineWidth: $model.lineWidth,
            zoomPercent: Int((zoom * 100).rounded()),
            isFitMode: fitMode,
            showStyleControls: model.selectedItem == nil,
            isAutoRedacting: isAutoRedacting,
            isRecognizingOCR: isRecognizingOCR,
            canUndo: model.canUndo,
            canRedo: model.canRedo,
            onUndo: { model.undo() },
            onRedo: { model.redo() },
            onZoomIn: { setZoom(zoom * 1.25) },
            onZoomOut: { setZoom(zoom / 1.25) },
            onFit: { fitMode = true },
            onActualSize: { setZoom(1.0) },
            onAutoRedact: autoRedactSensitiveData,
            onCopyOCR: copyOCRFromEditor
        )
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topToolbar
                    .background(StudioStyle.panel)

                Divider()

                EditorSelectedItemBar(
                    item: model.selectedItem,
                    activeTool: model.selectedTool,
                    isCropping: model.selectedTool == .crop,
                    canResetCrop: model.isCropped,
                    onApplyCrop: { model.applyCrop() },
                    onCancelCrop: { model.cancelCrop() },
                    onResetCrop: {
                        model.resetCrop()
                        model.selectedTool = .select
                    },
                    focusTextField: model.shouldFocusTextEditor,
                    onTextChange: { val in model.liveUpdateSelected { $0.text = val } },
                    onFontSizeChange: { val in
                        model.fontSize = val
                        model.updateSelected { $0.fontSize = val }
                    },
                    onLineWidthChange: { val in model.updateSelected { $0.lineWidth = val } },
                    onCounterChange: { val in model.updateSelected { $0.counterNumber = val } },
                    onSetAngle: { val in model.liveUpdateSelected { $0.setAngle(val) } },
                    onColorChange: { val in model.updateSelected { $0.color = val } },
                    onScaleChange: { val in model.liveUpdateSelected { $0.scaleFactor = val } },
                    onDuplicate: { model.duplicateSelected() },
                    onDelete: { model.deleteSelected() },
                    onDeselect: { model.selectItem(id: nil) },
                    onTextFocusConsumed: { model.consumeTextFocusRequest() }
                )

                Divider()

                GeometryReader { geo in
                    let z = zoom
                    let displayW = imgSize.width * z
                    let displayH = imgSize.height * z
                    let pad = extraPad * z

                    let titlebarH = model.showWindowFrame ? WindowTitlebarSpec.height * z : 0
                    let totalH = displayH + titlebarH

                    ScrollView([.horizontal, .vertical]) {
                        ZStack {
                            if model.showBackdrop {
                                Rectangle().fill(model.backdropPreset.gradient)
                            }
                            VStack(spacing: 0) {
                                if model.showWindowFrame {
                                    MacOSWindowHeaderView(scale: z)
                                        .frame(width: displayW, height: titlebarH)
                                }
                                ZStack {
                                    Image(nsImage: displayImage)
                                        .resizable()
                                        .frame(width: displayW, height: displayH)
                                    AnnotationCanvasView(
                                        model: model,
                                        baseImage: displayImage,
                                        zoomScale: z,
                                        blurredImage: blurredImage
                                    )
                                    .frame(width: displayW, height: displayH)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: (!isCropMode && (model.showBackdrop || model.showWindowFrame)) ? model.backdropCornerRadius * z : 0))
                            .shadow(
                                color: .black.opacity(model.showBackdrop && model.addShadow ? 0.4 : 0),
                                radius: model.backdropShadowRadius * z,
                                x: 0,
                                y: model.backdropShadowRadius * 0.4 * z
                            )
                        }
                        .frame(width: displayW + pad * 2, height: totalH + pad * 2)
                        .background {
                            Rectangle().fill(.black.opacity(0.18))
                                .shadow(color: .black.opacity(0.28), radius: 12, y: 5)
                                .opacity(model.showBackdrop ? 1 : 0)
                        }
                        .frame(
                            minWidth: geo.size.width,
                            minHeight: geo.size.height
                        )
                    }
                    .background(StudioStyle.Workspace())
                    .simultaneousGesture(
                        MagnifyGesture()
                            .onChanged { value in
                                let base = fitMode ? fitScale : manualZoom
                                let delta = value.magnification / max(0.01, lastMagnification)
                                lastMagnification = value.magnification
                                setZoom(base * delta)
                            }
                            .onEnded { _ in
                                lastMagnification = 1.0
                            }
                    )
                    .onChange(of: geo.size, initial: true) { _, newSize in
                        fitScale = computeFit(for: newSize)
                    }
                    .onChange(of: model.showBackdrop) { _, _ in fitScale = computeFit(for: geo.size) }
                    .onChange(of: model.backdropPadding) { _, _ in fitScale = computeFit(for: geo.size) }
                    .onChange(of: model.showWindowFrame) { _, _ in fitScale = computeFit(for: geo.size) }
                    .onChange(of: model.selectedTool) { _, _ in fitScale = computeFit(for: geo.size) }
                    .onChange(of: model.imageRevision) { _, _ in
                        fitScale = computeFit(for: geo.size)
                        blurredImage = nil
                        onImageSizeChange?(model.currentBaseImage.size)
                    }
                }

                Divider()

                EditorBottomBarView(
                    showBackdrop: $model.showBackdrop,
                    backdropPreset: $model.backdropPreset,
                    backdropPadding: $model.backdropPadding,
                    backdropCornerRadius: $model.backdropCornerRadius,
                    backdropShadowRadius: $model.backdropShadowRadius,
                    addShadow: $model.addShadow,
                    showWindowFrame: $model.showWindowFrame,
                    exportFormat: $settings.defaultExportFormat,
                    exportAt1x: $exportAt1x,
                    justCopied: $justCopied,
                    onClose: onClose,
                    onDelete: onDelete,
                    onCopy: copyAction,
                    onSaveToHistory: {
                        persistToHistory(model.renderFinalImage())
                    },
                    onSave: {
                        let rendered = model.renderFinalImage()
                        let exported = exportAt1x ? ImageExporter.downscaledTo1x(rendered) : rendered
                        onSave(exported, rendered)
                    }
                )
                .onChange(of: exportAt1x) { _, newValue in
                    EditorPreferences.exportAt1x = newValue
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(StudioStyle.panel)
            }

            if let toast = editorToast {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: toast.icon)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(toast.text)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.82)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                    .shadow(color: .black.opacity(0.3), radius: 8, y: 4)
                    .padding(.bottom, 64)
                }
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .onAppear {
            model.finishInitialLoading()
        }
        .onDisappear {
            justCopiedTask?.cancel()
            editorToastTask?.cancel()
            autoRedactTask?.cancel()
            ocrTask?.cancel()
            model.flushPendingEdits()
        }
        .task(id: blurTaskKey) {
            guard needsBlurredImage else { return }
            let revision = model.imageRevision
            let base = model.currentBaseImage
            let blurred = await BlurFilter.makeBlurredAsync(base, id: model.capturedItem.id, revision: revision)
            guard !Task.isCancelled, model.imageRevision == revision else { return }
            blurredImage = blurred
        }
        .editorKeyHandler(
            onDelete: { model.deleteSelected() },
            onEscape: {
                if model.selectedItemID != nil {
                    model.selectItem(id: nil)
                    return true
                }
                if model.selectedTool == .crop {
                    model.cancelCrop()
                    return true
                }
                return false
            },
            onSelectTool: { model.selectTool($0) },
            onCopy: copyAction,
            onUndo: { model.undo() },
            onRedo: { model.redo() },
            onDuplicate: { model.duplicateSelected() }
        )
        .editorKeyboardShortcuts(
            onFit: { fitMode = true },
            onZoomIn: { setZoom(zoom * 1.25) },
            onZoomOut: { setZoom(zoom / 1.25) }
        )
    }

    private func persistToHistory(_ image: NSImage, preencodedPNG: Data? = nil) {
        if let preencodedPNG {
            HistoryStore.shared.updateImage(
                image,
                for: model.capturedItem.id,
                preencodedPNG: preencodedPNG,
                sourceImage: model.capturedItem.image,
                editorState: model.exportEditorState()
            )
            model.markSaved()
            return
        }
        if let custom = onSaveToHistory {
            custom(image)
        } else {
            HistoryStore.shared.updateImage(
                image,
                for: model.capturedItem.id,
                sourceImage: model.capturedItem.image,
                editorState: model.exportEditorState()
            )
        }
        model.markSaved()
    }

    private func copyAction() {
        let finalImage = model.renderFinalImage()
        let clipboardImage = exportAt1x ? ImageExporter.downscaledTo1x(finalImage) : finalImage
        let historyPNG = exportAt1x ? nil : ImageExporter.pngData(from: finalImage)
        if let historyPNG {
            ImageExporter.copyToClipboard(pngData: historyPNG)
        } else {
            ImageExporter.copyToClipboard(clipboardImage)
        }
        if model.hasUnsavedChanges {
            persistToHistory(finalImage, preencodedPNG: historyPNG)
        }
        justCopiedTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) { justCopied = true }
        justCopiedTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.18)) { justCopied = false }
        }
    }
}

/// Заголовок окна в стиле macOS с тремя кнопками-светофорами
private struct MacOSWindowHeaderView: View {
    let scale: CGFloat

    var body: some View {
        HStack(spacing: WindowTitlebarSpec.buttonSpacing * scale) {
            ForEach(Array(WindowTitlebarSpec.trafficLightRGB.enumerated()), id: \.offset) { _, rgb in
                Circle()
                    .fill(Color(red: rgb.r, green: rgb.g, blue: rgb.b))
                    .frame(width: WindowTitlebarSpec.buttonDiameter * scale, height: WindowTitlebarSpec.buttonDiameter * scale)
                    .overlay(Circle().stroke(Color.black.opacity(WindowTitlebarSpec.borderWhiteAlpha), lineWidth: max(0.25, 0.5 * scale)))
            }
            Spacer()
        }
        .padding(.horizontal, WindowTitlebarSpec.leadingInset * scale)
        .frame(maxHeight: .infinity)
        .background(Color(white: WindowTitlebarSpec.backgroundWhite))
    }
}
