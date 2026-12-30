import SwiftUI
import AVKit
import Combine
import Observation

/// Модель состояния профессионального редактора видео
@Observable
@MainActor
public final class VideoEditorModel {
    public let videoURL: URL
    public let player: AVPlayer

    public var isPlaying: Bool = false
    public var currentTime: Double = 0.0
    public var duration: Double = 1.0

    // Обрезка (Trim In / Trim Out)
    public var trimStart: Double = 0.0 {
        didSet { scheduleStateSave() }
    }
    public var trimEnd: Double = 1.0 {
        didSet { scheduleStateSave() }
    }
    public var hasUserEditedTrim: Bool = false {
        didSet { scheduleStateSave() }
    }

    // Скорость воспроизведения (0.5x, 1x, 1.5x, 2x)
    public var playbackRate: Float = EditorPreferences.videoPlaybackRate {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.videoPlaybackRate = playbackRate
            scheduleStateSave()
        }
    }

    // Кадрирование (Crop) и Умный Зум (Smart Zoom)
    public var isCropping: Bool = false
    public var cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1) { // [0...1]
        didSet { scheduleStateSave() }
    }
    public var isSmartZoomEnabled: Bool = false {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoSmartZoomEnabled = isSmartZoomEnabled
            scheduleStateSave()
        }
    }

    // Настройки умного зума (масштаб, режим слежения, отъезд при бездействии)
    public var smartZoomScale: SmartZoomScale = .balanced {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoSmartZoomScale = smartZoomScale
            scheduleStateSave()
        }
    }
    public var smartZoomMode: SmartZoomMode = .onClicks {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoSmartZoomMode = smartZoomMode
            scheduleStateSave()
        }
    }
    public var autoZoomOutOnIdle: Bool = true {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoAutoZoomOutOnIdle = autoZoomOutOnIdle
            scheduleStateSave()
        }
    }

    // Траектория курсора мыши и динамическая камера (Smart Zoom / Camera Follow)
    public var cursorTrack: CursorTrack
    public var currentCameraFocus: CGPoint = CGPoint(x: 0.5, y: 0.5)
    public var currentCameraZoom: CGFloat = 1.0

    // Постпроцессинг нажатий клавиш (Keystrokes HUD)
    public var isKeystrokesEnabled: Bool = false {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoKeystrokesEnabled = isKeystrokesEnabled
            scheduleStateSave()
        }
    }
    public var keystrokeFilter: KeystrokeDisplayFilter = .all {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoKeystrokeFilter = keystrokeFilter
            scheduleStateSave()
        }
    }
    public var keystrokePosition: KeystrokePosition = .bottomCenter {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.videoKeystrokePosition = keystrokePosition
            scheduleStateSave()
        }
    }
    public var keystrokeSize: KeystrokeSize = .standard {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.videoKeystrokeSize = keystrokeSize
            scheduleStateSave()
        }
    }
    public var keystrokeTrack: KeystrokeTrack
    public var currentKeystrokeText: String?
    public var currentKeystrokeAlpha: CGFloat = 0.0

    // Постпроцессинг подсветки кликов мыши (Click Ripples)
    public var isClickHighlightsEnabled: Bool = false {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoClickHighlightsEnabled = isClickHighlightsEnabled
            scheduleStateSave()
        }
    }
    public var activeClickRipples: [ActiveClickRipple] = []

    // Постпроцессинг красного эффекта в месте ввода текста
    public var isTypingHighlightEnabled: Bool = false {
        didSet {
            updateCameraState()
            guard !isRestoringState else { return }
            EditorPreferences.videoTypingHighlightEnabled = isTypingHighlightEnabled
            scheduleStateSave()
        }
    }
    public var activeTypingEffects: [ActiveTypingEffect] = []

    // Аннотации
    public var annotations: [VideoAnnotationItem] = [] {
        didSet { scheduleStateSave() }
    }
    public var selectedAnnotationID: UUID?
    public var blurStyle: VideoBlurStyle = .frostedGlass {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.videoBlurStyle = blurStyle
            scheduleStateSave()
        }
    }
    public var blurIntensity: VideoBlurIntensity = .medium {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.videoBlurIntensity = blurIntensity
            scheduleStateSave()
        }
    }

    // Экспорт
    public var isExporting: Bool = false
    public var exportProgress: Double = 0.0
    public var exportStatusText: String = ""
    public var exportStartTime: Date?
    public var exportEstimatedSizeText: String = ""

    // Undo / Redo для trim, crop и аннотаций
    public struct EditSnapshot: Equatable {
        var trimStart: Double
        var trimEnd: Double
        var hasUserEditedTrim: Bool
        var cropRect: CGRect
        var annotations: [VideoAnnotationItem]
    }
    @ObservationIgnored private var undoStack: [EditSnapshot] = []
    @ObservationIgnored private var redoStack: [EditSnapshot] = []
    public private(set) var canUndo: Bool = false
    public private(set) var canRedo: Bool = false

    // Превью-кадры таймлайна (thumbnails)
    public var thumbnails: [NSImage] = []

    // Истинный размер видео (пиксели)
    public var naturalSize: CGSize = .zero

    @ObservationIgnored private var timeObserverToken: Any?
    @ObservationIgnored private var isLoopSeeking = false
    @ObservationIgnored public var isScrubbing = false
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private nonisolated(unsafe) var metadataTask: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var exportTask: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var saveStateTask: Task<Void, Never>?
    @ObservationIgnored private var isRestoringState: Bool = false

    public var hasCustomCrop: Bool {
        abs(cropRect.origin.x) > 0.002 ||
        abs(cropRect.origin.y) > 0.002 ||
        abs(cropRect.width - 1.0) > 0.002 ||
        abs(cropRect.height - 1.0) > 0.002
    }

    public var hasEdits: Bool {
        hasUserEditedTrim ||
        abs(playbackRate - 1.0) > 0.01 ||
        hasCustomCrop ||
        !annotations.isEmpty ||
        isSmartZoomEnabled ||
        isKeystrokesEnabled ||
        isClickHighlightsEnabled ||
        isTypingHighlightEnabled
    }

    public init(videoURL: URL, cursorTrack: CursorTrack? = nil, keystrokeTrack: KeystrokeTrack? = nil) {
        self.videoURL = videoURL
        let loaded = cursorTrack ?? CursorTrackRecorder.loadTrack(forVideoURL: videoURL) ?? CursorTrack()
        self.cursorTrack = loaded
        self.keystrokeTrack = keystrokeTrack ?? KeystrokeTrackRecorder.loadTrack(forVideoURL: videoURL) ?? KeystrokeTrack()
        let playerItem = AVPlayerItem(url: videoURL)
        self.player = AVPlayer(playerItem: playerItem)

        loadPersistedStateOrDefaults()
        setupPlayerObserver()
        loadVideoMetadata()
        updateCameraState()
    }

    isolated deinit {
        metadataTask?.cancel()
        exportTask?.cancel()
        saveStateTask?.cancel()
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        player.pause()
    }

    private func loadPersistedStateOrDefaults() {
        isRestoringState = true
        defer { isRestoringState = false }

        if let saved = VideoEditorStateStore.load(forVideoURL: videoURL) {
            trimStart = saved.trimStart
            trimEnd = saved.trimEnd
            hasUserEditedTrim = saved.hasUserEditedTrim
            playbackRate = saved.playbackRate
            cropRect = saved.cropRect
            isSmartZoomEnabled = saved.isSmartZoomEnabled
            smartZoomScale = saved.smartZoomScale
            smartZoomMode = saved.smartZoomMode
            autoZoomOutOnIdle = saved.autoZoomOutOnIdle
            blurStyle = saved.blurStyle
            blurIntensity = saved.blurIntensity
            annotations = saved.annotations.map { $0.toAnnotationItem() }
            isKeystrokesEnabled = saved.isKeystrokesEnabled
            keystrokeFilter = saved.keystrokeFilter
            keystrokePosition = saved.keystrokePosition
            keystrokeSize = saved.keystrokeSize
            isTypingHighlightEnabled = saved.isTypingHighlightEnabled
            isClickHighlightsEnabled = saved.isClickHighlightsEnabled
        } else {
            playbackRate = EditorPreferences.videoPlaybackRate
            isSmartZoomEnabled = EditorPreferences.videoSmartZoomEnabled
            smartZoomScale = EditorPreferences.videoSmartZoomScale
            smartZoomMode = EditorPreferences.videoSmartZoomMode
            autoZoomOutOnIdle = EditorPreferences.videoAutoZoomOutOnIdle
            blurStyle = EditorPreferences.videoBlurStyle
            blurIntensity = EditorPreferences.videoBlurIntensity
            isKeystrokesEnabled = EditorPreferences.videoKeystrokesEnabled
            keystrokeFilter = EditorPreferences.videoKeystrokeFilter
            keystrokePosition = EditorPreferences.videoKeystrokePosition
            keystrokeSize = EditorPreferences.videoKeystrokeSize
            isTypingHighlightEnabled = EditorPreferences.videoTypingHighlightEnabled
            isClickHighlightsEnabled = EditorPreferences.videoClickHighlightsEnabled
        }
    }

    private func currentPersistedState() -> VideoEditorState {
        VideoEditorState(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            playbackRate: playbackRate,
            cropRect: cropRect,
            isSmartZoomEnabled: isSmartZoomEnabled,
            smartZoomScale: smartZoomScale,
            smartZoomMode: smartZoomMode,
            autoZoomOutOnIdle: autoZoomOutOnIdle,
            blurStyle: blurStyle,
            blurIntensity: blurIntensity,
            annotations: annotations.map { SavedVideoAnnotation(from: $0) },
            isKeystrokesEnabled: isKeystrokesEnabled,
            keystrokeFilter: keystrokeFilter,
            keystrokePosition: keystrokePosition,
            keystrokeSize: keystrokeSize,
            isTypingHighlightEnabled: isTypingHighlightEnabled,
            isClickHighlightsEnabled: isClickHighlightsEnabled
        )
    }

    private func scheduleStateSave() {
        guard !isRestoringState else { return }
        saveStateTask?.cancel()
        saveStateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            VideoEditorStateStore.save(self.currentPersistedState(), forVideoURL: self.videoURL)
        }
    }

    private func flushStateSave() {
        saveStateTask?.cancel()
        saveStateTask = nil
        VideoEditorStateStore.save(currentPersistedState(), forVideoURL: videoURL)
    }

    public func currentExportOptions(gifFPS: Int = 15) -> VideoExportOptions {
        return VideoExportOptions(
            trimStart: trimStart,
            trimEnd: trimEnd,
            playbackRate: playbackRate,
            cropRect: hasCustomCrop ? cropRect : nil,
            gifFPS: max(5, min(30, gifFPS)),
            outputFPS: nil,
            annotations: annotations,
            blurStyle: blurStyle,
            blurIntensity: blurIntensity,
            smartZoom: isSmartZoomEnabled,
            smartZoomScale: smartZoomScale,
            smartZoomMode: smartZoomMode,
            autoZoomOutOnIdle: autoZoomOutOnIdle,
            cursorTrack: cursorTrack,
            showKeystrokes: isKeystrokesEnabled,
            keystrokeTrack: keystrokeTrack,
            keystrokeFilter: keystrokeFilter,
            keystrokePosition: keystrokePosition,
            keystrokeSize: keystrokeSize,
            showClicks: isClickHighlightsEnabled,
            showTypingHighlight: isTypingHighlightEnabled
        )
    }

    public func updateCameraState() {
        let newFocus: CGPoint
        let newZoom: CGFloat
        if isSmartZoomEnabled {
            let state = cursorTrack.cameraState(
                at: currentTime,
                scale: smartZoomScale,
                mode: smartZoomMode,
                autoZoomOutOnIdle: autoZoomOutOnIdle
            )
            newFocus = state.focus
            newZoom = state.zoom
        } else {
            newFocus = CGPoint(x: 0.5, y: 0.5)
            newZoom = 1.0
        }

        if abs(currentCameraFocus.x - newFocus.x) > 0.0005 || abs(currentCameraFocus.y - newFocus.y) > 0.0005 {
            currentCameraFocus = newFocus
        }
        if abs(currentCameraZoom - newZoom) > 0.0005 {
            currentCameraZoom = newZoom
        }

        if isKeystrokesEnabled, let active = keystrokeTrack.activeKeystroke(at: currentTime, filter: keystrokeFilter) {
            if currentKeystrokeText != active.text {
                currentKeystrokeText = active.text
            }
            if abs(currentKeystrokeAlpha - active.alpha) > 0.01 {
                currentKeystrokeAlpha = active.alpha
            }
        } else {
            if currentKeystrokeText != nil {
                currentKeystrokeText = nil
            }
            if currentKeystrokeAlpha != 0 {
                currentKeystrokeAlpha = 0
            }
        }

        let newRipples = isClickHighlightsEnabled ? cursorTrack.activeClickRipples(at: currentTime) : []
        if activeClickRipples != newRipples {
            activeClickRipples = newRipples
        }

        let newTyping = isTypingHighlightEnabled
            ? keystrokeTrack.activeTypingEffects(at: currentTime, cursorTrack: cursorTrack)
            : []
        if activeTypingEffects != newTyping {
            activeTypingEffects = newTyping
        }
    }

    public func videoContentRect(in containerSize: CGSize) -> CGRect {
        guard naturalSize.width > 0, naturalSize.height > 0, containerSize.width > 0, containerSize.height > 0 else {
            return CGRect(origin: .zero, size: containerSize)
        }
        let scale = min(containerSize.width / naturalSize.width, containerSize.height / naturalSize.height)
        let w = naturalSize.width * scale
        let h = naturalSize.height * scale
        let x = (containerSize.width - w) / 2
        let y = (containerSize.height - h) / 2
        return CGRect(x: x, y: y, width: w, height: h)
    }

    public func registerExportTask(_ task: Task<Void, Never>) {
        exportTask?.cancel()
        exportTask = task
    }

    public func clearExportTask() {
        exportTask = nil
    }

    public func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        isExporting = false
        exportProgress = 0.0
        exportStatusText = ""
    }

    public func cleanup() {
        if saveStateTask != nil {
            flushStateSave()
        }
        metadataTask?.cancel()
        metadataTask = nil
        exportTask?.cancel()
        exportTask = nil
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
            timeObserverToken = nil
        }
        cancellables.removeAll()
        player.pause()
    }

    private func setupPlayerObserver() {
        let interval = CMTime(value: 1, timescale: 30)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let sec = time.seconds
                guard sec.isFinite else { return }
                if abs(self.currentTime - sec) > 0.002 {
                    self.currentTime = sec
                    self.updateCameraState()
                }
                // Зацикливание внутри диапазона trimStart...trimEnd только во время воспроизведения
                if self.isPlaying && !self.isScrubbing && !self.isLoopSeeking && sec >= self.trimEnd {
                    self.isLoopSeeking = true
                    let target = CMTime(seconds: self.trimStart, preferredTimescale: 600)
                    self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.isLoopSeeking = false
                            if self.isPlaying {
                                self.player.play()
                                self.player.rate = self.playbackRate
                            }
                        }
                    }
                }
            }
        }

        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: player.currentItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.seek(to: self.trimStart, exact: true)
                if self.isPlaying {
                    self.player.play()
                    self.player.rate = self.playbackRate
                }
            }
            .store(in: &cancellables)
    }

    private func loadVideoMetadata() {
        metadataTask?.cancel()
        metadataTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let asset = AVURLAsset(url: self.videoURL)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize) {
                let transform = (try? await track.load(.preferredTransform)) ?? .identity
                guard !Task.isCancelled else { return }
                self.naturalSize = VideoAnnotationBurnIn.displaySize(
                    naturalSize: size,
                    preferredTransform: transform
                )
            }
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0 {
                guard !Task.isCancelled else { return }
                self.duration = dur
                if !self.hasUserEditedTrim {
                    let wasRestoring = self.isRestoringState
                    self.isRestoringState = true
                    self.trimEnd = dur
                    self.isRestoringState = wasRestoring
                } else {
                    let wasRestoring = self.isRestoringState
                    self.isRestoringState = true
                    self.trimStart = min(max(0, self.trimStart), max(0, dur - 0.1))
                    self.trimEnd = min(dur, max(self.trimStart + 0.1, self.trimEnd))
                    self.isRestoringState = wasRestoring
                }
                await self.generateThumbnails(count: 10)
            }
        }
    }

    private func generateThumbnails(count: Int) async {
        let duration = self.duration
        let url = self.videoURL
        let thumbs: [NSImage] = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return [] }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 100)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)

            var times: [CMTime] = []
            for i in 0..<count {
                times.append(CMTime(seconds: (duration / Double(count)) * Double(i), preferredTimescale: 600))
            }

            var result: [NSImage] = []
            result.reserveCapacity(count)
            do {
                for try await imageResult in generator.images(for: times) {
                    if Task.isCancelled { break }
                    let cgImage = try imageResult.image
                    result.append(NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                }
            } catch {
                // Частичный filmstrip допустим
            }
            return result
        }.value

        guard !Task.isCancelled else { return }
        self.thumbnails = thumbs
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func play() {
        if currentTime < trimStart || currentTime >= trimEnd {
            seek(to: trimStart, exact: true)
        }
        player.play()
        player.rate = playbackRate
        isPlaying = true
    }

    public func pause() {
        player.pause()
        isPlaying = false
    }

    public func seek(to time: Double, exact: Bool = true) {
        let clamped = max(0, min(duration, time))
        currentTime = clamped
        updateCameraState()
        player.currentItem?.cancelPendingSeeks()
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        let tolerance = exact ? CMTime.zero : CMTime(seconds: 0.03, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    public func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player.rate = rate
        }
    }

    // Размытие конфиденциальных данных (Blur / Redact)
    public var hasBlurAnnotations: Bool {
        annotations.contains(where: { $0.type == .blur })
    }

    public func pushUndoSnapshot() {
        let snap = EditSnapshot(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            cropRect: cropRect,
            annotations: annotations
        )
        if undoStack.last == snap { return }
        undoStack.append(snap)
        if undoStack.count > 40 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        canUndo = !undoStack.isEmpty
        canRedo = false
    }

    public func undo() {
        guard let prev = undoStack.popLast() else { return }
        let current = EditSnapshot(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            cropRect: cropRect,
            annotations: annotations
        )
        redoStack.append(current)
        applySnapshot(prev)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        let current = EditSnapshot(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            cropRect: cropRect,
            annotations: annotations
        )
        undoStack.append(current)
        applySnapshot(next)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func applySnapshot(_ snap: EditSnapshot) {
        isRestoringState = true
        trimStart = snap.trimStart
        trimEnd = snap.trimEnd
        hasUserEditedTrim = snap.hasUserEditedTrim
        cropRect = snap.cropRect
        annotations = snap.annotations
        isRestoringState = false
        scheduleStateSave()
    }

    public func setTrimInAtPlayhead() {
        pushUndoSnapshot()
        hasUserEditedTrim = true
        trimStart = max(0, min(currentTime, trimEnd - 0.2))
    }

    public func setTrimOutAtPlayhead() {
        pushUndoSnapshot()
        hasUserEditedTrim = true
        trimEnd = min(duration, max(currentTime, trimStart + 0.2))
    }

    public func resetTrim() {
        pushUndoSnapshot()
        hasUserEditedTrim = false
        trimStart = 0
        trimEnd = duration
    }

    public func addAnnotation(type: VideoAnnotationType = .blur) {
        pushUndoSnapshot()
        let offset = CGFloat(annotations.count % 5) * 0.035
        let rect = CGRect(
            x: min(0.65, 0.30 + offset),
            y: min(0.65, 0.30 + offset),
            width: 0.25,
            height: 0.16
        )
        let newItem = VideoAnnotationItem(type: .blur, rect: rect)
        annotations.append(newItem)
        selectedAnnotationID = newItem.id
    }

    public func beginEditGesture() {
        pushUndoSnapshot()
    }

    public func updateAnnotation(_ item: VideoAnnotationItem) {
        if let idx = annotations.firstIndex(where: { $0.id == item.id }) {
            annotations[idx] = item
        }
    }

    public func removeAnnotation(id: UUID) {
        pushUndoSnapshot()
        if selectedAnnotationID == id {
            selectedAnnotationID = nil
        }
        annotations.removeAll { $0.id == id }
    }
}
