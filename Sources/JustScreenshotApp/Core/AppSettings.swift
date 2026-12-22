import Foundation
import Carbon
import Observation

/// Сервис настроек приложения
@Observable
@MainActor
public final class AppSettings {
    public static let shared = AppSettings()

    public enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
        case area
        case window
        case recording
        case repeatCapture
        case ocr
        case history

        public var id: String { rawValue }

        var primaryKey: String {
            switch self {
            case .area: return Keys.shortcutArea
            case .window: return Keys.shortcutWindow
            case .recording: return Keys.shortcutRecording
            case .repeatCapture: return Keys.shortcutRepeat
            case .ocr: return Keys.shortcutOCR
            case .history: return Keys.shortcutHistory
            }
        }

        var altKey: String {
            primaryKey + "_alt"
        }

        var defaultPrimary: ShortcutKey? {
            switch self {
            case .area: return DefaultShortcuts.area
            case .window: return DefaultShortcuts.window
            case .recording: return DefaultShortcuts.recording
            case .repeatCapture: return DefaultShortcuts.repeatCapture
            case .ocr: return DefaultShortcuts.ocr
            case .history: return nil
            }
        }
    }

    private enum Keys {
        static let playSound = "settings_playSound"
        static let copyToClipboardOnCapture = "settings_copyToClipboardOnCapture"
        static let showQuickAccessHUD = "settings_showQuickAccessHUD"
        static let hudLifetimeSeconds = "settings_hudLifetimeSeconds"
        static let defaultExportFormat = "settings_defaultExportFormat"
        static let hasCompletedOnboarding = "settings_hasCompletedOnboarding"
        static let defaultSaveDirectory = "settings_defaultSaveDirectory"
        static let shortcutArea = "settings_shortcut_area"
        static let shortcutWindow = "settings_shortcut_window"
        static let shortcutRecording = "settings_shortcut_recording"
        static let shortcutRepeat = "settings_shortcut_repeat"
        static let shortcutHistory = "settings_shortcut_history"
        static let shortcutOCR = "settings_shortcut_ocr"
        static let showFloatingBar = "settings_show_floating_bar"
        static let lastCapturedRect = "settings_last_captured_rect"
        static let recordingCountdown = "settings_recording_countdown"
        static let dimOutsideRecordingArea = "settings_dim_outside_recording"
        static let recordKeystrokes = "settings_record_keystrokes"
        static let recordSystemAudio = "settings_record_system_audio"
        static let recordMicrophone = "settings_record_microphone"
        static let recordingFrameRate = "settings_recording_frame_rate"
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Язык интерфейса (единый источник истины — LocalizationManager)
    public var language: AppLanguage {
        get { LocalizationManager.shared.currentLanguage }
        set { LocalizationManager.shared.setLanguage(newValue) }
    }

    // Настройки захвата
    public var playSound: Bool {
        didSet { defaults.set(playSound, forKey: Keys.playSound) }
    }

    public var copyToClipboardOnCapture: Bool {
        didSet { defaults.set(copyToClipboardOnCapture, forKey: Keys.copyToClipboardOnCapture) }
    }

    public enum ExportImageFormat: String, CaseIterable, Identifiable, Sendable {
        case png
        case jpeg
        case webp

        public var id: String { rawValue }
        public var displayName: String { rawValue.uppercased() }
    }

    public var showQuickAccessHUD: Bool {
        didSet { defaults.set(showQuickAccessHUD, forKey: Keys.showQuickAccessHUD) }
    }

    /// Время автоскрытия HUD в секундах (0 = не скрывать автоматически)
    public var hudLifetimeSeconds: Int {
        didSet { defaults.set(hudLifetimeSeconds, forKey: Keys.hudLifetimeSeconds) }
    }

    /// Формат сохранения скриншотов по умолчанию
    public var defaultExportFormat: ExportImageFormat {
        didSet { defaults.set(defaultExportFormat.rawValue, forKey: Keys.defaultExportFormat) }
    }

    public var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }

    public var defaultSaveDirectoryPath: String {
        didSet { defaults.set(defaultSaveDirectoryPath, forKey: Keys.defaultSaveDirectory) }
    }

    public var showFloatingBarDuringRecording: Bool {
        didSet { defaults.set(showFloatingBarDuringRecording, forKey: Keys.showFloatingBar) }
    }

    /// Последняя захваченная область для быстрого повтора (Repeat Last Capture)
    public var lastCapturedRect: CGRect? {
        didSet { Self.saveRect(lastCapturedRect, key: Keys.lastCapturedRect, defaults: defaults) }
    }

    /// Обратный отсчет перед записью (0 = без отсчета, 3 = 3 сек)
    public var recordingCountdownSeconds: Int {
        didSet { defaults.set(recordingCountdownSeconds, forKey: Keys.recordingCountdown) }
    }

    /// Затемнять экран вокруг выбранной области записи
    public var dimOutsideRecordingArea: Bool {
        didSet { defaults.set(dimOutsideRecordingArea, forKey: Keys.dimOutsideRecordingArea) }
    }

    /// Записывать нажатия клавиш для пост-обработки в видеоредакторе (пароли автоматически пропускаются)
    public var recordKeystrokes: Bool {
        didSet { defaults.set(recordKeystrokes, forKey: Keys.recordKeystrokes) }
    }

    /// Записывать системный звук при видеозаписи
    public var recordSystemAudio: Bool {
        didSet { defaults.set(recordSystemAudio, forKey: Keys.recordSystemAudio) }
    }

    /// Записывать микрофон при видеозаписи (macOS 15+)
    public var recordMicrophone: Bool {
        didSet { defaults.set(recordMicrophone, forKey: Keys.recordMicrophone) }
    }

    /// Целевая частота кадров при записи видео (5, 10, 15, 24, 30 или 60 fps)
    public static let supportedRecordingFrameRates: [Int] = [5, 10, 15, 24, 30, 60]

    public var recordingFrameRate: Int {
        didSet {
            let normalized = Self.supportedRecordingFrameRates.contains(recordingFrameRate) ? recordingFrameRate : 60
            if normalized != recordingFrameRate {
                recordingFrameRate = normalized
                return
            }
            defaults.set(recordingFrameRate, forKey: Keys.recordingFrameRate)
        }
    }

    // Горячие клавиши (Основной вариант + Альтернативный)
    public var shortcutArea: ShortcutKey? {
        didSet { savePrimaryShortcut(shortcutArea, key: ShortcutAction.area.primaryKey) }
    }
    public var shortcutAreaAlt: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutAreaAlt, key: ShortcutAction.area.altKey) }
    }

    public var shortcutWindow: ShortcutKey? {
        didSet { savePrimaryShortcut(shortcutWindow, key: ShortcutAction.window.primaryKey) }
    }
    public var shortcutWindowAlt: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutWindowAlt, key: ShortcutAction.window.altKey) }
    }

    public var shortcutRecording: ShortcutKey? {
        didSet { savePrimaryShortcut(shortcutRecording, key: ShortcutAction.recording.primaryKey) }
    }
    public var shortcutRecordingAlt: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutRecordingAlt, key: ShortcutAction.recording.altKey) }
    }

    public var shortcutRepeat: ShortcutKey? {
        didSet { savePrimaryShortcut(shortcutRepeat, key: ShortcutAction.repeatCapture.primaryKey) }
    }
    public var shortcutRepeatAlt: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutRepeatAlt, key: ShortcutAction.repeatCapture.altKey) }
    }

    public var shortcutHistory: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutHistory, key: ShortcutAction.history.primaryKey) }
    }
    public var shortcutHistoryAlt: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutHistoryAlt, key: ShortcutAction.history.altKey) }
    }

    public var shortcutOCR: ShortcutKey? {
        didSet { savePrimaryShortcut(shortcutOCR, key: ShortcutAction.ocr.primaryKey) }
    }
    public var shortcutOCRAlt: ShortcutKey? {
        didSet { saveOptionalShortcut(shortcutOCRAlt, key: ShortcutAction.ocr.altKey) }
    }

    public struct DefaultShortcuts {
        public static let defaultMod = UInt32(cmdKey | shiftKey)
        public static let repeatMod = UInt32(cmdKey | optionKey)

        public static let area = ShortcutKey(keyCode: UInt32(kVK_ANSI_5), keyChar: "5", modifiers: defaultMod)
        public static let window = ShortcutKey(keyCode: UInt32(kVK_ANSI_4), keyChar: "4", modifiers: defaultMod)
        public static let recording = ShortcutKey(keyCode: UInt32(kVK_ANSI_3), keyChar: "3", modifiers: defaultMod)
        public static let repeatCapture = ShortcutKey(keyCode: UInt32(kVK_ANSI_5), keyChar: "5", modifiers: repeatMod)
        public static let ocr = ShortcutKey(keyCode: UInt32(kVK_ANSI_6), keyChar: "6", modifiers: repeatMod)
    }

    internal init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.playSound = defaults.object(forKey: Keys.playSound) as? Bool ?? true
        self.copyToClipboardOnCapture = defaults.object(forKey: Keys.copyToClipboardOnCapture) as? Bool ?? true
        self.showQuickAccessHUD = defaults.object(forKey: Keys.showQuickAccessHUD) as? Bool ?? true
        self.hudLifetimeSeconds = defaults.object(forKey: Keys.hudLifetimeSeconds) as? Int ?? 9
        self.defaultExportFormat = ExportImageFormat(rawValue: defaults.string(forKey: Keys.defaultExportFormat) ?? "") ?? .png
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)

        let defaultMovies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first?.path ?? ""
        self.defaultSaveDirectoryPath = defaults.string(forKey: Keys.defaultSaveDirectory) ?? defaultMovies
        self.showFloatingBarDuringRecording = defaults.object(forKey: Keys.showFloatingBar) as? Bool ?? true
        self.lastCapturedRect = Self.loadRect(key: Keys.lastCapturedRect, defaults: defaults)
        self.recordingCountdownSeconds = defaults.object(forKey: Keys.recordingCountdown) as? Int ?? 0
        self.dimOutsideRecordingArea = defaults.object(forKey: Keys.dimOutsideRecordingArea) as? Bool ?? true
        self.recordKeystrokes = defaults.object(forKey: Keys.recordKeystrokes) as? Bool ?? true
        self.recordSystemAudio = defaults.object(forKey: Keys.recordSystemAudio) as? Bool ?? false
        self.recordMicrophone = defaults.object(forKey: Keys.recordMicrophone) as? Bool ?? false
        let storedFPS = defaults.object(forKey: Keys.recordingFrameRate) as? Int ?? 60
        self.recordingFrameRate = Self.supportedRecordingFrameRates.contains(storedFPS) ? storedFPS : 60

        self.shortcutArea = Self.loadPrimaryShortcut(key: ShortcutAction.area.primaryKey, defaultValue: DefaultShortcuts.area, defaults: defaults)
        self.shortcutAreaAlt = Self.loadShortcut(key: ShortcutAction.area.altKey, defaults: defaults)

        self.shortcutWindow = Self.loadPrimaryShortcut(key: ShortcutAction.window.primaryKey, defaultValue: DefaultShortcuts.window, defaults: defaults)
        self.shortcutWindowAlt = Self.loadShortcut(key: ShortcutAction.window.altKey, defaults: defaults)

        self.shortcutRecording = Self.loadPrimaryShortcut(key: ShortcutAction.recording.primaryKey, defaultValue: DefaultShortcuts.recording, defaults: defaults)
        self.shortcutRecordingAlt = Self.loadShortcut(key: ShortcutAction.recording.altKey, defaults: defaults)

        self.shortcutRepeat = Self.loadPrimaryShortcut(key: ShortcutAction.repeatCapture.primaryKey, defaultValue: DefaultShortcuts.repeatCapture, defaults: defaults)
        self.shortcutRepeatAlt = Self.loadShortcut(key: ShortcutAction.repeatCapture.altKey, defaults: defaults)

        self.shortcutHistory = Self.loadShortcut(key: ShortcutAction.history.primaryKey, defaults: defaults)
        self.shortcutHistoryAlt = Self.loadShortcut(key: ShortcutAction.history.altKey, defaults: defaults)

        self.shortcutOCR = Self.loadPrimaryShortcut(key: ShortcutAction.ocr.primaryKey, defaultValue: DefaultShortcuts.ocr, defaults: defaults)
        self.shortcutOCRAlt = Self.loadShortcut(key: ShortcutAction.ocr.altKey, defaults: defaults)
    }

    public func shortcutPair(for action: ShortcutAction) -> (primary: ShortcutKey?, alternate: ShortcutKey?) {
        switch action {
        case .area: return (shortcutArea, shortcutAreaAlt)
        case .window: return (shortcutWindow, shortcutWindowAlt)
        case .recording: return (shortcutRecording, shortcutRecordingAlt)
        case .repeatCapture: return (shortcutRepeat, shortcutRepeatAlt)
        case .ocr: return (shortcutOCR, shortcutOCRAlt)
        case .history: return (shortcutHistory, shortcutHistoryAlt)
        }
    }

    /// Проверяет, занято ли сочетание другим слотом
    public func hasConflict(_ candidate: ShortcutKey, excludingTargetID: String) -> Bool {
        for action in ShortcutAction.allCases {
            let pair = shortcutPair(for: action)
            if "primary:\(action.rawValue)" != excludingTargetID, let primary = pair.primary, primary == candidate {
                return true
            }
            if "alt:\(action.rawValue)" != excludingTargetID, let alt = pair.alternate, alt == candidate {
                return true
            }
        }
        return false
    }

    private static let shortcutEncoder = JSONEncoder()
    private static let shortcutDecoder = JSONDecoder()

    private func savePrimaryShortcut(_ shortcut: ShortcutKey?, key: String) {
        if let shortcut {
            defaults.removeObject(forKey: key + "_cleared")
            saveShortcut(shortcut, key: key)
        } else {
            defaults.removeObject(forKey: key)
            defaults.set(true, forKey: key + "_cleared")
        }
    }

    private static func loadPrimaryShortcut(key: String, defaultValue: ShortcutKey, defaults: UserDefaults) -> ShortcutKey? {
        if defaults.bool(forKey: key + "_cleared") {
            return nil
        }
        return loadShortcut(key: key, defaults: defaults) ?? defaultValue
    }

    /// Проверяет, совпадает ли сочетание со штатными шорткатами скриншотов macOS (⌘⇧3, ⌘⇧4, ⌘⇧5)
    public static func isSystemScreenshotShortcut(_ shortcut: ShortcutKey) -> Bool {
        let mod = UInt32(cmdKey | shiftKey)
        guard shortcut.modifiers == mod else { return false }
        let code = Int(shortcut.keyCode)
        return code == kVK_ANSI_3 || code == kVK_ANSI_4 || code == kVK_ANSI_5
    }

    public var hasSystemScreenshotConflict: Bool {
        for action in ShortcutAction.allCases {
            let pair = shortcutPair(for: action)
            if let p = pair.primary, Self.isSystemScreenshotShortcut(p) { return true }
            if let a = pair.alternate, Self.isSystemScreenshotShortcut(a) { return true }
        }
        return false
    }

    private func saveShortcut(_ shortcut: ShortcutKey, key: String) {
        if let data = try? Self.shortcutEncoder.encode(shortcut) {
            defaults.set(data, forKey: key)
        }
    }

    private func saveOptionalShortcut(_ shortcut: ShortcutKey?, key: String) {
        if let shortcut {
            saveShortcut(shortcut, key: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func loadShortcut(key: String, defaults: UserDefaults) -> ShortcutKey? {
        guard let data = defaults.data(forKey: key),
              let shortcut = try? shortcutDecoder.decode(ShortcutKey.self, from: data) else {
            return nil
        }
        return shortcut
    }

    private static func saveRect(_ rect: CGRect?, key: String, defaults: UserDefaults) {
        if let rect {
            let dict: [String: Double] = [
                "x": Double(rect.origin.x),
                "y": Double(rect.origin.y),
                "w": Double(rect.size.width),
                "h": Double(rect.size.height)
            ]
            defaults.set(dict, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }

    private static func loadRect(key: String, defaults: UserDefaults) -> CGRect? {
        guard let dict = defaults.dictionary(forKey: key) as? [String: Double],
              let x = dict["x"], let y = dict["y"], let w = dict["w"], let h = dict["h"] else {
            return nil
        }
        return CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h))
    }

    public func resetHotkeysToDefaults() {
        shortcutArea = DefaultShortcuts.area
        shortcutAreaAlt = nil
        shortcutWindow = DefaultShortcuts.window
        shortcutWindowAlt = nil
        shortcutRecording = DefaultShortcuts.recording
        shortcutRecordingAlt = nil
        shortcutRepeat = DefaultShortcuts.repeatCapture
        shortcutRepeatAlt = nil
        shortcutHistory = nil
        shortcutHistoryAlt = nil
        shortcutOCR = DefaultShortcuts.ocr
        shortcutOCRAlt = nil
    }
}
