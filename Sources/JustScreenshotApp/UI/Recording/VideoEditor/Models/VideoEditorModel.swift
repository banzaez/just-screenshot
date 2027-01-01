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
    @ObservationIgnored var undoStack: [EditSnapshot] = []
    @ObservationIgnored var redoStack: [EditSnapshot] = []
    public internal(set) var canUndo: Bool = false
    public internal(set) var canRedo: Bool = false

    // Превью-кадры таймлайна (thumbnails)
    public var thumbnails: [NSImage] = []

    // Истинный размер видео (пиксели)
    public var naturalSize: CGSize = .zero

    @ObservationIgnored var timeObserverToken: Any?
    @ObservationIgnored var isLoopSeeking = false
    @ObservationIgnored public var isScrubbing = false
    @ObservationIgnored var cancellables = Set<AnyCancellable>()
    @ObservationIgnored nonisolated(unsafe) var metadataTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) var exportTask: Task<Void, Never>?
    @ObservationIgnored nonisolated(unsafe) var saveStateTask: Task<Void, Never>?
    @ObservationIgnored var isRestoringState: Bool = false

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

}
