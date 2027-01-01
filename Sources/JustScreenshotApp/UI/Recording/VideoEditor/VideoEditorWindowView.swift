import SwiftUI
import AVKit

/// Главное окно профессионального видеоредактора
public struct VideoEditorWindowView: View {
    static let minimumSize = CGSize(width: 1040, height: 540)

    var model: VideoEditorModel
    var onDelete: (() -> Void)?
    @State private var justCopied = false
    @State private var justCopiedTask: Task<Void, Never>?
    @State private var confirmDelete = false
    @State private var activeExportRunID: UUID?

    public init(
        model: VideoEditorModel,
        onDelete: (() -> Void)? = nil
    ) {
        self.model = model
        self.onDelete = onDelete
    }

    public var body: some View {
        ZStack {
            VisualEffectView(material: .sidebar, blendingMode: .behindWindow, state: .active)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // 1. Верхний тулбар
                VideoEditorToolbarView(
                    model: model,
                    justCopied: justCopied,
                    onCopy: { performCopy() },
                    onExportMP4: { performExport(format: .mp4) },
                    onExportGIF: { performExport(format: .gif) },
                    onExportWebP: { performExport(format: .webp) },
                    onDelete: onDelete != nil ? { confirmDelete = true } : nil
                )
                .zIndex(1)

                // 2. Основная рабочая область (Плеер + Canvas оверлей + Crop вне зума)
                // Вынесена в отдельный subview, чтобы 30 Гц тики камеры/рипплов/кейстроков не перерисовывали тулбар
                VideoEditorStageView(model: model)
                    .zIndex(0)

                // 3. Нижняя панель (Таймлайн и управление воспроизведением)
                VStack(spacing: 0) {
                    VideoTimelineView(model: model)

                    HStack(spacing: 16) {
                        Button {
                            model.seek(to: model.currentTime - 1.0)
                        } label: {
                            Image(systemName: "gobackward")
                                .font(.system(size: 14))
                        }
                        .buttonStyle(.plain)
                        .help(L("video_editor.back_1s"))
                        .accessibilityLabel(L("video_editor.back_1s"))

                        Button {
                            model.togglePlayPause()
                        } label: {
                            Image(systemName: model.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                                .font(.system(size: 32))
                                .foregroundColor(StudioStyle.highlight)
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.space, modifiers: [])
                        .help(L("video_editor.play_pause"))
                        .accessibilityLabel(L("video_editor.play_pause"))

                        Button {
                            model.seek(to: model.currentTime + 1.0)
                        } label: {
                            Image(systemName: "goforward")
                                .font(.system(size: 14))
                        }
                        .buttonStyle(.plain)
                        .help(L("video_editor.forward_1s"))
                        .accessibilityLabel(L("video_editor.forward_1s"))

                        Divider().frame(height: 18)

                        HStack(spacing: 10) {
                            Button {
                                model.setTrimInAtPlayhead()
                            } label: {
                                Image(systemName: "arrow.right.to.line")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("i", modifiers: [])
                            .help(L("video_editor.set_trim_in"))
                            .accessibilityLabel(L("video_editor.set_trim_in"))

                            Button {
                                model.setTrimOutAtPlayhead()
                            } label: {
                                Image(systemName: "arrow.left.to.line")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .buttonStyle(.plain)
                            .keyboardShortcut("o", modifiers: [])
                            .help(L("video_editor.set_trim_out"))
                            .accessibilityLabel(L("video_editor.set_trim_out"))

                            if model.hasUserEditedTrim {
                                Button {
                                    model.resetTrim()
                                } label: {
                                    Image(systemName: "arrow.counterclockwise")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(StudioStyle.highlight)
                                }
                                .buttonStyle(.plain)
                                .help(L("video_editor.reset_trim"))
                                .accessibilityLabel(L("video_editor.reset_trim"))
                            }
                        }

                        Divider().frame(height: 18)

                        HStack(spacing: 10) {
                            Button {
                                model.undo()
                            } label: {
                                Image(systemName: "arrow.uturn.backward")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(!model.canUndo)
                            .opacity(model.canUndo ? 1 : 0.35)
                            .keyboardShortcut("z", modifiers: [.command])
                            .help(L("editor.undo"))
                            .accessibilityLabel(L("editor.undo"))

                            Button {
                                model.redo()
                            } label: {
                                Image(systemName: "arrow.uturn.forward")
                                    .font(.system(size: 12))
                            }
                            .buttonStyle(.plain)
                            .disabled(!model.canRedo)
                            .opacity(model.canRedo ? 1 : 0.35)
                            .keyboardShortcut("z", modifiers: [.command, .shift])
                            .help(L("editor.redo"))
                            .accessibilityLabel(L("editor.redo"))
                        }

                        Spacer()

                        let effectiveDuration = max(0, (model.trimEnd - model.trimStart) / Double(max(0.1, model.playbackRate)))
                        Text(L("video_editor.duration", String(format: "%.1f", effectiveDuration)))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(StudioStyle.panel)
                }
                .zIndex(1)
            }
            .disabled(model.isExporting)

            // Полнооконный оверлей экспорта с кнопкой отмены
            if model.isExporting {
                ZStack {
                    Color.black.opacity(0.72)
                        .ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView(value: model.exportProgress)
                            .progressViewStyle(.linear)
                            .frame(width: 240)
                        Text(model.exportStatusText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white)
                        HStack(spacing: 10) {
                            if let eta = formattedExportETA() {
                                Text(L("video_editor.export_eta", eta))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            if !model.exportEstimatedSizeText.isEmpty {
                                Text(L("video_editor.export_est_size", model.exportEstimatedSizeText))
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Button(L("video_editor.cancel_export")) {
                            model.cancelExport()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(24)
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: Self.minimumSize.width, minHeight: Self.minimumSize.height)
        .preferredColorScheme(.dark)
        .confirmationDialog(
            L("delete_confirm.title"),
            isPresented: $confirmDelete,
            titleVisibility: .visible
        ) {
            Button(L("history.delete_button"), role: .destructive) {
                onDelete?()
            }
            Button(L("alert.cancel"), role: .cancel) {}
        } message: {
            Text(L("delete_confirm.message"))
        }
        .background(
            Group {
                Button("") { model.seek(to: model.currentTime - (1.0 / 30.0), exact: true) }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") { model.seek(to: model.currentTime + (1.0 / 30.0), exact: true) }
                    .keyboardShortcut(.rightArrow, modifiers: [])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        .onDisappear {
            justCopiedTask?.cancel()
        }
        .editorKeyHandler(
            onDelete: {
                if let id = model.selectedAnnotationID {
                    model.removeAnnotation(id: id)
                }
            },
            onEscape: {
                if model.selectedAnnotationID != nil {
                    model.selectedAnnotationID = nil
                    return true
                }
                if model.isCropping {
                    model.isCropping = false
                    return true
                }
                return false
            }
        )
    }

    private func formattedExportETA() -> String? {
        guard let start = model.exportStartTime, model.exportProgress >= 0.05 else { return nil }
        let elapsed = Date().timeIntervalSince(start)
        let remaining = max(0, elapsed * (1.0 - model.exportProgress) / model.exportProgress)
        let secs = Int(remaining.rounded())
        if secs >= 60 {
            return String(format: "%d:%02d", secs / 60, secs % 60)
        }
        return L("unit.seconds_short", secs)
    }

    private func estimateExportSizeText(format: ExportFormat) -> String {
        let trimDur = max(0.1, (model.trimEnd - model.trimStart) / Double(max(0.1, model.playbackRate)))
        let totalDur = max(0.1, model.duration)
        let ratio = min(1.0, trimDur / totalDur)
        let srcBytes = (try? FileManager.default.attributesOfItem(atPath: model.videoURL.path)[.size] as? NSNumber)?.doubleValue ?? 0
        let estBytes: Double
        switch format {
        case .mp4:
            estBytes = srcBytes > 0 ? srcBytes * ratio : trimDur * 750_000
        case .gif:
            estBytes = max(120_000, trimDur * 1_100_000)
        case .webp:
            estBytes = max(80_000, trimDur * 420_000)
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(estBytes))
    }

    private enum ExportFormat {
        case mp4
        case gif
        case webp
    }

    private func triggerCopiedBadge() {
        justCopiedTask?.cancel()
        withAnimation(.easeInOut(duration: 0.15)) { justCopied = true }
        justCopiedTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) { justCopied = false }
        }
    }

    private func runExportTask(
        statusText: String,
        estimatedSizeText: String,
        operation: @escaping @Sendable (@escaping @Sendable (Double) -> Void) async throws -> Void,
        onSuccess: @escaping @MainActor () -> Void
    ) {
        let runID = UUID()
        activeExportRunID = runID
        model.pause()
        model.isExporting = true
        model.exportProgress = 0.0
        model.exportStartTime = Date()
        model.exportEstimatedSizeText = estimatedSizeText
        model.exportStatusText = statusText

        let task = Task { @MainActor in
            defer {
                if self.activeExportRunID == runID {
                    self.activeExportRunID = nil
                    self.model.clearExportTask()
                }
            }
            do {
                let onProgress: @Sendable (Double) -> Void = { progress in
                    Task { @MainActor in
                        guard self.activeExportRunID == runID else { return }
                        self.model.exportProgress = progress
                    }
                }
                try await operation(onProgress)
                try Task.checkCancellation()
                guard self.activeExportRunID == runID else { return }
                self.model.isExporting = false
                onSuccess()
            } catch is CancellationError {
                guard self.activeExportRunID == runID else { return }
                self.model.isExporting = false
            } catch {
                guard self.activeExportRunID == runID else { return }
                self.model.isExporting = false
                let alert = NSAlert()
                alert.messageText = L("video_editor.export_error")
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
        model.registerExportTask(task)
    }

    private func performCopy() {
        if !model.hasEdits {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([model.videoURL as NSURL])
            triggerCopiedBadge()
            return
        }

        let options = model.currentExportOptions()
        let sourceURL = model.videoURL
        let tempDir = FileManager.default.temporaryDirectory
        cleanupStaleCopiedClips(in: tempDir)
        let targetURL = tempDir.appendingPathComponent("JustScreenshot-Clip-\(UUID().uuidString.prefix(8)).mp4")

        runExportTask(
            statusText: L("video_editor.exporting_mp4"),
            estimatedSizeText: estimateExportSizeText(format: .mp4),
            operation: { onProgress in
                try await VideoExportService.shared.exportVideo(
                    sourceURL: sourceURL,
                    destinationURL: targetURL,
                    options: options,
                    progressHandler: onProgress
                )
            },
            onSuccess: {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([targetURL as NSURL])
                self.triggerCopiedBadge()
            }
        )
    }

    private func cleanupStaleCopiedClips(in tempDir: URL) {
        Task.detached(priority: .utility) {
            let cutoff = Date().addingTimeInterval(-3600)
            guard let urls = try? FileManager.default.contentsOfDirectory(
                at: tempDir,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { return }
            for url in urls where url.lastPathComponent.hasPrefix("JustScreenshot-Clip-") && url.pathExtension == "mp4" {
                if let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                   date < cutoff {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    private func performExport(format: ExportFormat) {
        model.pause()

        let savePanel = NSSavePanel()
        let statusText: String
        switch format {
        case .mp4:
            savePanel.allowedContentTypes = [.mpeg4Movie]
            savePanel.nameFieldStringValue = "VideoEdit.mp4"
            statusText = L("video_editor.exporting_mp4")
        case .gif:
            savePanel.allowedContentTypes = [.gif]
            savePanel.nameFieldStringValue = "Animation.gif"
            statusText = L("video_editor.exporting_gif")
        case .webp:
            savePanel.allowedContentTypes = [.webP]
            savePanel.nameFieldStringValue = "Animation.webp"
            statusText = L("video_editor.exporting_webp")
        }
        savePanel.directoryURL = ImageExporter.defaultSaveDirectoryURL()
        savePanel.canCreateDirectories = true

        NSApp.activate()
        guard savePanel.runModal() == .OK, let targetURL = savePanel.url else { return }

        let options = model.currentExportOptions(gifFPS: 15)
        let sourceURL = model.videoURL

        runExportTask(
            statusText: statusText,
            estimatedSizeText: estimateExportSizeText(format: format),
            operation: { onProgress in
                switch format {
                case .mp4:
                    try await VideoExportService.shared.exportVideo(
                        sourceURL: sourceURL,
                        destinationURL: targetURL,
                        options: options,
                        progressHandler: onProgress
                    )
                case .gif:
                    try await VideoExportService.shared.exportGIF(
                        sourceURL: sourceURL,
                        destinationURL: targetURL,
                        options: options,
                        progressHandler: onProgress
                    )
                case .webp:
                    try await VideoExportService.shared.exportWebP(
                        sourceURL: sourceURL,
                        destinationURL: targetURL,
                        options: options,
                        progressHandler: onProgress
                    )
                }
            },
            onSuccess: {
                if format == .mp4 {
                    let crop = self.model.hasCustomCrop ? self.model.cropRect : CGRect(x: 0, y: 0, width: 1, height: 1)
                    let outW = max(1, Int(self.model.naturalSize.width * crop.width))
                    let outH = max(1, Int(self.model.naturalSize.height * crop.height))
                    let outDur = max(0.1, (self.model.trimEnd - self.model.trimStart) / Double(max(0.1, self.model.playbackRate)))
                    HistoryStore.shared.addVideo(
                        url: targetURL,
                        width: outW,
                        height: outH,
                        duration: outDur
                    )
                }
                NSWorkspace.shared.activateFileViewerSelecting([targetURL])
            }
        )
    }
}

/// Изолированная сцена предпросмотра видеоредактора:
/// 30 Гц обновления камеры, рипплов и кейстроков инвалидируют только этот subview, не затрагивая тулбар.
private struct VideoEditorStageView: View {
    var model: VideoEditorModel

    var body: some View {
        ZStack {
            Color.black

            GeometryReader { geo in
                let containerSize = geo.size
                let videoRect = model.videoContentRect(in: containerSize)

                let zoom = model.isSmartZoomEnabled ? model.currentCameraZoom : 1.0
                let maxPanX = max(0, (videoRect.width * (zoom - 1.0)) / 2)
                let maxPanY = max(0, (videoRect.height * (zoom - 1.0)) / 2)

                let rawPanX = (0.5 - model.currentCameraFocus.x) * videoRect.width * (zoom - 1.0)
                let rawPanY = (0.5 - model.currentCameraFocus.y) * videoRect.height * (zoom - 1.0)

                let panX = min(maxPanX, max(-maxPanX, rawPanX))
                let panY = min(maxPanY, max(-maxPanY, rawPanY))

                ZStack {
                    Group {
                        VideoPlayerRepresentable(player: model.player)
                        VideoOverlayCanvasView(model: model)

                        // Постпроцессинг подсветки кликов мыши в координатах исходного видео
                        if model.isClickHighlightsEnabled && !model.activeClickRipples.isEmpty {
                            ZStack {
                                ForEach(Array(model.activeClickRipples.enumerated()), id: \.offset) { _, ripple in
                                    let radius = 8.0 + ripple.progress * 24.0
                                    let alpha = Double(max(0, 1.0 - ripple.progress))
                                    let px = videoRect.origin.x + ripple.point.x * videoRect.width
                                    let py = videoRect.origin.y + ripple.point.y * videoRect.height
                                    let strokeColor: Color = ripple.isRightClick ? Color(red: 1.0, green: 0.65, blue: 0.25) : Color(red: 0.35, green: 0.72, blue: 1.0)
                                    let fillColor: Color = ripple.isRightClick ? Color(red: 1.0, green: 0.6, blue: 0.2) : Color(red: 0.2, green: 0.6, blue: 1.0)

                                    Circle()
                                        .fill(fillColor.opacity(0.24 * alpha))
                                        .overlay(Circle().stroke(strokeColor.opacity(0.85 * alpha), lineWidth: 2.2))
                                        .frame(width: radius * 2, height: radius * 2)
                                        .position(x: px, y: py)
                                }
                            }
                            .allowsHitTesting(false)
                        }

                        // Постпроцессинг красного эффекта в месте ввода текста
                        if model.isTypingHighlightEnabled && !model.activeTypingEffects.isEmpty {
                            ZStack {
                                ForEach(Array(model.activeTypingEffects.enumerated()), id: \.offset) { _, effect in
                                    let radius = 6.0 + effect.progress * 18.0
                                    let alpha = Double(max(0, 1.0 - effect.progress))
                                    let px = videoRect.origin.x + effect.point.x * videoRect.width
                                    let py = videoRect.origin.y + effect.point.y * videoRect.height

                                    Circle()
                                        .fill(Color.red.opacity(0.26 * alpha))
                                        .overlay(Circle().stroke(Color.red.opacity(0.9 * alpha), lineWidth: 2.0))
                                        .shadow(color: Color.red.opacity(0.5 * alpha), radius: 6)
                                        .frame(width: radius * 2, height: radius * 2)
                                        .position(x: px, y: py)
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .scaleEffect(zoom, anchor: .center)
                    .offset(x: panX, y: panY)
                    .animation(.interpolatingSpring(stiffness: 110, damping: 16), value: model.currentCameraFocus)
                    .animation(.interpolatingSpring(stiffness: 110, damping: 16), value: model.currentCameraZoom)
                    .animation(.easeInOut(duration: 0.28), value: model.isSmartZoomEnabled)

                    // Рамка кадрирования всегда находится в координатах незумированного кадра
                    if model.isCropping {
                        NormalizedCropOverlayView(
                            cropRect: Bindable(model).cropRect,
                            containerSize: containerSize,
                            contentRect: videoRect,
                            onBeginEdit: { model.beginEditGesture() }
                        )
                    } else if model.hasCustomCrop {
                        // Неинтерактивная маска активного кропа после выхода из режима кадрирования
                        let cropPixelRect = CGRect(
                            x: videoRect.origin.x + model.cropRect.origin.x * videoRect.width,
                            y: videoRect.origin.y + model.cropRect.origin.y * videoRect.height,
                            width: max(1, model.cropRect.width * videoRect.width),
                            height: max(1, model.cropRect.height * videoRect.height)
                        )
                        ZStack(alignment: .topLeading) {
                            Path { path in
                                path.addRect(CGRect(origin: .zero, size: containerSize))
                                path.addRect(cropPixelRect)
                            }
                            .fill(Color.black.opacity(0.62), style: FillStyle(eoFill: true))
                            Rectangle()
                                .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                                .frame(width: cropPixelRect.width, height: cropPixelRect.height)
                                .position(x: cropPixelRect.midX, y: cropPixelRect.midY)
                        }
                        .allowsHitTesting(false)
                    }

                    // Постпроцессинг бейджа нажатых клавиш (Keystrokes HUD) с учётом Smart Zoom
                    if model.isKeystrokesEnabled,
                       let text = model.currentKeystrokeText,
                       model.currentKeystrokeAlpha > 0.001 {
                        let resolvedPos = model.keystrokePosition.resolved(
                            cameraFocus: model.currentCameraFocus,
                            cameraZoom: zoom
                        )
                        let sizeScale = CGFloat(model.keystrokeSize.rawValue)
                        let edgeInset: CGFloat = 24
                        let alignment: Alignment = {
                            switch resolvedPos {
                            case .bottomCenter: return .bottom
                            case .bottomLeft: return .bottomLeading
                            case .bottomRight: return .bottomTrailing
                            case .topCenter: return .top
                            }
                        }()

                        Text(text)
                            .font(.system(size: 16 * sizeScale, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16 * sizeScale)
                            .padding(.vertical, 9 * sizeScale)
                            .background(
                                RoundedRectangle(cornerRadius: 10 * sizeScale, style: .continuous)
                                    .fill(Color(red: 0.07, green: 0.07, blue: 0.09).opacity(0.92))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10 * sizeScale, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 1.2)
                                    )
                            )
                            .shadow(color: .black.opacity(0.55), radius: 10, y: 3)
                            .padding(edgeInset)
                            .frame(width: videoRect.width, height: videoRect.height, alignment: alignment)
                            .position(x: videoRect.midX, y: videoRect.midY)
                            .opacity(Double(model.currentKeystrokeAlpha))
                            .animation(.easeInOut(duration: 0.2), value: resolvedPos)
                            .allowsHitTesting(false)
                    }
                }
            }
            .clipped()
        }
        .contentShape(Rectangle())
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
