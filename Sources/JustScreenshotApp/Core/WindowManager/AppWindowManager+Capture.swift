import AppKit
import ScreenCaptureKit

extension AppWindowManager {
    // MARK: - Оверлеи выбора

    func toggleCapturePalette() {
        switch recordingPhase {
        case .preparing:
            startActiveRecording()
        case .recording:
            stopScreenRecording()
        case .idle:
            if overlayWindows.isEmpty {
                startAreaCapture()
            } else {
                closeAllOverlays()
            }
        case .selectingArea, .countdown, .starting, .stopping:
            break
        }
    }

    public func startWindowCapture() {
        guard !overlayState.isCapturePreparing else { return }
        overlayState.isCapturePreparing = true
        Task { [weak self] in
            defer { self?.overlayState.isCapturePreparing = false }
            guard let self else { return }
            guard await ScreenCaptureService.shared.ensurePermission() else { return }
            self.cancelActiveTimedCapture()
            self.presentWindowOverlays()
        }
    }

    private func presentWindowOverlays() {
        presentSelectionOverlays(
            mode: .windowOnly,
            needsSampler: false,
            onCompleteRect: { _, _ in },
            onCompleteWindow: { [weak self] scWindow in
                Task { [weak self] in await self?.captureWindowAndShowHUD(scWindow: scWindow) }
            },
            onCancel: {}
        )
    }

    public func startAreaCapture(delaySeconds: Int = 0) {
        guard !overlayState.isCapturePreparing else { return }
        overlayState.isCapturePreparing = true
        Task { [weak self] in
            defer { self?.overlayState.isCapturePreparing = false }
            guard let self else { return }
            guard await ScreenCaptureService.shared.ensurePermission() else { return }
            self.cancelActiveTimedCapture()
            self.presentAreaOverlays(delaySeconds: delaySeconds)
        }
    }

    // MARK: - Быстрый захват текста (Text Capture / OCR)

    public func startTextCapture() {
        guard !overlayState.isCapturePreparing else { return }
        overlayState.isCapturePreparing = true
        Task { [weak self] in
            defer { self?.overlayState.isCapturePreparing = false }
            guard let self else { return }
            guard await ScreenCaptureService.shared.ensurePermission() else { return }
            self.cancelActiveTimedCapture()
            self.presentTextCaptureOverlays()
        }
    }

    private func presentTextCaptureOverlays() {
        presentSelectionOverlays(
            mode: .areaOnly,
            needsSampler: true,
            onCompleteRect: { [weak self] rect, overlayIDs in
                Task { [weak self] in
                    await self?.captureRectAndRecognizeText(rect: rect, excludingWindowIDs: overlayIDs)
                }
            },
            onCompleteWindow: { [weak self] scWindow in
                Task { [weak self] in
                    await self?.captureWindowAndRecognizeText(scWindow: scWindow)
                }
            },
            onCancel: {}
        )
    }

    private func captureRectAndRecognizeText(rect: CGRect, excludingWindowIDs: [CGWindowID]) async {
        do {
            let image = try await ScreenCaptureService.shared.captureRect(rect, excludingWindowIDs: excludingWindowIDs)
            await recognizeTextAndNotify(in: image)
        } catch {
            AppLogger.capture.error("Text capture error: \(error.localizedDescription, privacy: .public)")
            hudStack.showToast(text: error.localizedDescription, icon: "exclamationmark.triangle")
        }
    }

    private func captureWindowAndRecognizeText(scWindow: SCWindow) async {
        do {
            let image = try await ScreenCaptureService.shared.captureWindow(windowID: CGWindowID(scWindow.windowID))
            await recognizeTextAndNotify(in: image)
        } catch {
            AppLogger.capture.error("Text capture error: \(error.localizedDescription, privacy: .public)")
            hudStack.showToast(text: error.localizedDescription, icon: "exclamationmark.triangle")
        }
    }

    private func recognizeTextAndNotify(in image: NSImage) async {
        hudStack.showToast(text: L("hud.recognizing"), icon: "text.viewfinder", autoDismiss: false)
        let text = await TextRecognizer.recognize(in: image)
        if !text.isEmpty {
            ImageExporter.copyText(text)
            SoundEffects.playShutter()
            hudStack.showToast(text: L("hud.ocr_copied", text.count), icon: "text.viewfinder")
        } else {
            NSSound.beep()
            hudStack.showToast(text: L("hud.ocr_not_found"), icon: "text.viewfinder")
        }
    }

    private func presentAreaOverlays(delaySeconds: Int = 0) {
        let palette = delaySeconds == 0 && recordingPhase == .idle
            ? CapturePaletteState() : nil
        presentSelectionOverlays(
            mode: .areaOnly,
            needsSampler: true,
            onCompleteRect: { [weak self] rect, overlayIDs in
                guard let self else { return }
                if palette?.tool == .video {
                    self.enterRecordingSetup(appKitRect: ScreenCoordinateSpace.appKitRect(fromQuartz: rect))
                } else if palette?.tool == .text {
                    Task { [weak self] in await self?.captureRectAndRecognizeText(rect: rect, excludingWindowIDs: overlayIDs) }
                } else if delaySeconds > 0 {
                    self.startTimedAreaCountdown(
                        rect: rect,
                        excludingWindowIDs: overlayIDs,
                        seconds: delaySeconds
                    )
                } else {
                    Task { [weak self] in
                        await self?.captureRectAndShowHUD(rect: rect, excludingWindowIDs: overlayIDs)
                    }
                }
            },
            onCompleteWindow: { [weak self] scWindow in
                guard let self else { return }
                if palette?.tool == .video {
                    self.enterRecordingSetup(appKitRect: ScreenCoordinateSpace.appKitRect(fromQuartz: scWindow.frame))
                } else if palette?.tool == .text {
                    Task { [weak self] in await self?.captureWindowAndRecognizeText(scWindow: scWindow) }
                } else if delaySeconds > 0 {
                    self.startTimedAreaCountdown(
                        rect: scWindow.frame,
                        excludingWindowIDs: [],
                        seconds: delaySeconds
                    )
                } else {
                    Task { [weak self] in
                        await self?.captureWindowAndShowHUD(scWindow: scWindow)
                    }
                }
            },
            onCancel: {},
            configureOverlays: palette.map { palette in
                { [weak self] token, overlays in
                    for overlay in overlays {
                        guard let view = overlay.contentView as? AreaSelectionNSView else { continue }
                        view.installPalette(palette) { [weak self, weak view] action in
                            guard let self, self.overlayToken == token else { return }
                            switch action {
                            case .select(let tool):
                                palette.tool = tool
                            case .move:
                                palette.atBottom.toggle()
                            case .cancel:
                                self.closeAllOverlays()
                                return
                            case .repeatLast:
                                self.closeAllOverlays()
                                self.repeatLastCapture()
                                return
                            case .history:
                                self.closeAllOverlays()
                                self.showHistory()
                                return
                            case .screen:
                                palette.tool = .area
                                view?.captureFullCurrentScreen()
                                return
                            }
                            for window in self.overlayWindows {
                                (window.contentView as? AreaSelectionNSView)?.refreshPalette()
                            }
                        }
                    }
                }
            }
        )
    }

    public func cancelActiveTimedCapture() {
        timedCaptureSession?.cancelAndClose()
        timedCaptureSession = nil
    }

    /// Отсчет таймера после разметки области с сохранением затемнения и возможностью отмены по Esc
    private func startTimedAreaCountdown(
        rect: CGRect,
        excludingWindowIDs: [CGWindowID],
        seconds: Int
    ) {
        cancelActiveTimedCapture()

        let appKitRect = ScreenCoordinateSpace.appKitRect(fromQuartz: rect)
        let screens = activeScreens()
        let dimWindows = screens.map { screen in
            let win = RecordingDimOverlayWindow(screen: screen, holeRect: appKitRect)
            win.orderFrontRegardless()
            return win
        }

        var captureExcludingIDs = excludingWindowIDs
        for win in dimWindows where win.windowNumber > 0 {
            captureExcludingIDs.append(CGWindowID(win.windowNumber))
        }

        let center = CGPoint(x: appKitRect.midX, y: appKitRect.midY)
        let escMonitor = EscapeMonitor()

        let countdownWindow = CountdownOverlayWindow(seconds: seconds, centerPoint: center) { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, let session = self.timedCaptureSession, !session.isCancelled else { return }
                self.cancelActiveTimedCapture()
                // 50мс пауза для надёжного завершения композитинга WindowServer без оверлеев
                try? await Task.sleep(nanoseconds: 50_000_000)
                await self.captureRectAndShowHUD(rect: rect, excludingWindowIDs: captureExcludingIDs)
            }
        }
        if countdownWindow.windowNumber > 0 {
            captureExcludingIDs.append(CGWindowID(countdownWindow.windowNumber))
        }

        let session = TimedCaptureSession(
            dimWindows: dimWindows,
            countdownWindow: countdownWindow,
            escMonitor: escMonitor
        )
        timedCaptureSession = session

        escMonitor.start(includeGlobal: true, useHotKeyFallback: true) { [weak self] in
            self?.cancelActiveTimedCapture()
        }

        NSApp.activate()
        countdownWindow.makeKeyAndOrderFront(nil)
    }

    /// Повтор захвата предыдущей области экрана (Repeat Last Capture)
    /// Мгновенный захват всего текущего экрана
    public func captureFullScreen() {
        guard !overlayState.isCapturePreparing else { return }
        overlayState.isCapturePreparing = true
        Task { [weak self] in
            defer { self?.overlayState.isCapturePreparing = false }
            guard let self else { return }
            guard await ScreenCaptureService.shared.ensurePermission() else { return }
            guard let screen = ScreenCoordinateSpace.targetScreen(for: NSEvent.mouseLocation) ?? NSScreen.main else { return }
            self.cancelActiveTimedCapture()
            let quartzRect = ScreenCoordinateSpace.quartzRect(fromAppKit: screen.frame)
            await self.captureRectAndShowHUD(rect: quartzRect)
        }
    }

    public func repeatLastCapture() {
        guard let rect = AppSettings.shared.lastCapturedRect else {
            startAreaCapture()
            return
        }
        guard !overlayState.isCapturePreparing else { return }
        overlayState.isCapturePreparing = true
        Task { [weak self] in
            defer { self?.overlayState.isCapturePreparing = false }
            guard let self else { return }
            guard await ScreenCaptureService.shared.ensurePermission() else { return }
            self.cancelActiveTimedCapture()
            await self.captureRectAndShowHUD(rect: rect)
        }
    }

    // MARK: - Захват

    func captureRectAndShowHUD(rect: CGRect, excludingWindowIDs: [CGWindowID] = []) async {
        do {
            let image = try await ScreenCaptureService.shared.captureRect(rect, excludingWindowIDs: excludingWindowIDs)
            AppSettings.shared.lastCapturedRect = rect
            processCapturedItem(CapturedItem(image: image, rect: rect))
        } catch {
            AppLogger.capture.error("Capture error: \(error.localizedDescription, privacy: .public)")
            hudStack.showToast(text: error.localizedDescription, icon: "exclamationmark.triangle")
        }
    }

    func captureWindowAndShowHUD(scWindow: SCWindow) async {
        do {
            let image = try await ScreenCaptureService.shared.captureWindow(windowID: CGWindowID(scWindow.windowID))
            processCapturedItem(CapturedItem(image: image, rect: scWindow.frame))
        } catch {
            AppLogger.capture.error("Capture window error: \(error.localizedDescription, privacy: .public)")
            hudStack.showToast(text: error.localizedDescription, icon: "exclamationmark.triangle")
        }
    }

    func processCapturedItem(_ item: CapturedItem) {
        let shouldCopy = AppSettings.shared.copyToClipboardOnCapture
        let pngData: Data? = shouldCopy ? ImageExporter.pngData(from: item.image) : nil
        if shouldCopy {
            if let pngData {
                ImageExporter.copyToClipboard(pngData: pngData)
            } else {
                ImageExporter.copyToClipboard(item.image)
            }
        }
        history.add(item.image, id: item.id, preencodedPNG: pngData)
        if AppSettings.shared.autoSaveCaptures,
           let saveDir = ImageExporter.defaultSaveDirectoryURL(),
           let cgImage = ImageExporter.cgImage(from: item.image) {
            let format = AppSettings.shared.defaultExportFormat
            let existingPNG = (format == .png ? pngData : nil)
            let captureDate = item.timestamp
            Task.detached(priority: .utility) {
                guard let data = existingPNG ?? ImageExporter.encode(cgImage, format: format) else {
                    AppLogger.export.error("Auto-save encode failed for \(format.displayName, privacy: .public)")
                    return
                }
                let baseName = ImageExporter.formattedFilename(prefix: "Screenshot", format: format, date: captureDate)
                let ext = format.fileExtension
                let stem = (baseName as NSString).deletingPathExtension
                for attempt in 1...999 {
                    let filename = attempt == 1 ? baseName : "\(stem) (\(attempt)).\(ext)"
                    let targetURL = saveDir.appendingPathComponent(filename)
                    do {
                        try data.write(to: targetURL, options: .withoutOverwriting)
                        return
                    } catch let error as CocoaError where error.code == .fileWriteFileExists {
                        continue
                    } catch {
                        let nsError = error as NSError
                        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EEXIST) {
                            continue
                        }
                        AppLogger.export.error("Auto-save failed to write \(targetURL.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                        return
                    }
                }
            }
        }
        SoundEffects.playShutter()
        if AppSettings.shared.showQuickAccessHUD {
            showQuickAccessHUD(item: item)
        }
    }

    // MARK: - HUD

    public func showQuickAccessHUD(item: CapturedItem) {
        let cachedThumb = history.cachedThumbnail(for: HistoryEntry(
            id: item.id,
            date: item.timestamp,
            width: Int(item.image.size.width),
            height: Int(item.image.size.height),
            kind: .image
        ))
        hudStack.show(
            item: item,
            thumbnail: cachedThumb,
            actions: HUDStackManager.Actions(
                onAnnotate: { [weak self] in self?.openAnnotationEditor(item: item) },
                onSave: { ImageExporter.saveImageWithDialog(item.image, defaultName: "Screenshot") },
                onCopy: { ImageExporter.copyToClipboard(item.image) },
                onPin: { [weak self] in self?.pin(image: item.image, id: item.id) },
                onOCR: { [weak self] completion in self?.recognizeText(in: item.image, completion: completion) },
                onDelete: { [weak self] in self?.deleteCapturedItem(id: item.id) }
            )
        )
    }

    public func deleteCapturedItem(id: UUID) {
        history.delete(id: id)
        hudStack.dismiss(itemID: id)
        closeEditorSilently(id: id)
        closePinsForItem(id: id)
    }

    // MARK: - OCR

    func recognizeText(in image: NSImage, completion: @escaping (String) -> Void) {
        Task { @MainActor in
            let text = await TextRecognizer.recognize(in: image)
            if !text.isEmpty { ImageExporter.copyText(text) }
            completion(text)
        }
    }
}
