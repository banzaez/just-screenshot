import Foundation
import Carbon
import Observation
import UniformTypeIdentifiers

/// Сервис настроек приложения
@Observable
@MainActor
public final class AppSettings {
    public static let shared = AppSettings()

    private enum Keys {
        static let playSound = "settings_playSound"
        static let copyToClipboardOnCapture = "settings_copyToClipboardOnCapture"
        static let showQuickAccessHUD = "settings_showQuickAccessHUD"
        static let hudLifetimeSeconds = "settings_hudLifetimeSeconds"
        static let defaultExportFormat = "settings_defaultExportFormat"
        static let autoSaveCaptures = "settings_autoSaveCaptures"
        static let hasCompletedOnboarding = "settings_hasCompletedOnboarding"
        static let defaultSaveDirectory = "settings_defaultSaveDirectory"
        static let captureShortcut = "settings_captureShortcut"
        static let showFloatingBar = "settings_show_floating_bar"
        static let lastCapturedRect = "settings_last_captured_rect"
        static let recordingCountdown = "settings_recording_countdown"
        static let dimOutsideRecordingArea = "settings_dim_outside_recording"
        static let recordKeystrokes = "settings_record_keystrokes"
        static let recordSystemAudio = "settings_record_system_audio"
        static let recordMicrophone = "settings_record_microphone"
        static let recordingFrameRate = "settings_recording_frame_rate"
        static let historyMaxAgeDays = "settings_historyMaxAgeDays"
        static let historyMaxStorageGB = "settings_historyMaxStorageGB"
        static let enableURLSchemeCommands = "settings_enableURLSchemeCommands"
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

        public var fileExtension: String {
            switch self {
            case .png: return "png"
            case .jpeg: return "jpg"
            case .webp: return "webp"
            }
        }

        public var utType: UTType {
            switch self {
            case .png: return .png
            case .jpeg: return .jpeg
            case .webp: return UTType(filenameExtension: "webp") ?? .data
            }
        }

        public static func from(fileExtension ext: String) -> ExportImageFormat? {
            switch ext.lowercased() {
            case "png": return .png
            case "jpg", "jpeg": return .jpeg
            case "webp": return .webp
            default: return nil
            }
        }
    }

    public var showQuickAccessHUD: Bool {
        didSet { defaults.set(showQuickAccessHUD, forKey: Keys.showQuickAccessHUD) }
    }

    /// Время автоскрытия HUD в секундах (0 = не скрывать автоматически)
    public var hudLifetimeSeconds: Int {
        didSet { defaults.set(hudLifetimeSeconds, forKey: Keys.hudLifetimeSeconds) }
    }

    /// Формат сохранения скриншотов по умолчанию (запоминает последний выбор в редакторе)
    public var defaultExportFormat: ExportImageFormat {
        didSet { defaults.set(defaultExportFormat.rawValue, forKey: Keys.defaultExportFormat) }
    }

    /// Автоматически сохранять каждый снимок в выбранную папку по умолчанию
    public var autoSaveCaptures: Bool {
        didSet { defaults.set(autoSaveCaptures, forKey: Keys.autoSaveCaptures) }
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

    /// Автоматическое удаление старых записей истории (0 = без лимита)
    public static let supportedHistoryMaxAgeDays: [Int] = [0, 7, 30, 90]

    public var historyMaxAgeDays: Int {
        didSet {
            let normalized = Self.supportedHistoryMaxAgeDays.contains(historyMaxAgeDays) ? historyMaxAgeDays : 0
            if normalized != historyMaxAgeDays {
                historyMaxAgeDays = normalized
                return
            }
            defaults.set(historyMaxAgeDays, forKey: Keys.historyMaxAgeDays)
        }
    }

    /// Лимит объёма истории на диске в ГБ (0 = без лимита)
    public static let supportedHistoryMaxStorageGB: [Int] = [0, 1, 2, 5]

    public var historyMaxStorageGB: Int {
        didSet {
            let normalized = Self.supportedHistoryMaxStorageGB.contains(historyMaxStorageGB) ? historyMaxStorageGB : 0
            if normalized != historyMaxStorageGB {
                historyMaxStorageGB = normalized
                return
            }
            defaults.set(historyMaxStorageGB, forKey: Keys.historyMaxStorageGB)
        }
    }

    /// Разрешить внешние команды по URL-схеме `justscreenshot://`
    public var enableURLSchemeCommands: Bool {
        didSet { defaults.set(enableURLSchemeCommands, forKey: Keys.enableURLSchemeCommands) }
    }

    public var captureShortcut: ShortcutKey {
        didSet { saveShortcut(captureShortcut, key: Keys.captureShortcut) }
    }

    public static let defaultCaptureShortcut = ShortcutKey(keyCode: UInt32(kVK_ANSI_2), keyChar: "2")

    internal init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.playSound = defaults.object(forKey: Keys.playSound) as? Bool ?? true
        self.copyToClipboardOnCapture = defaults.object(forKey: Keys.copyToClipboardOnCapture) as? Bool ?? true
        self.showQuickAccessHUD = defaults.object(forKey: Keys.showQuickAccessHUD) as? Bool ?? true
        self.hudLifetimeSeconds = defaults.object(forKey: Keys.hudLifetimeSeconds) as? Int ?? 9
        self.defaultExportFormat = ExportImageFormat(rawValue: defaults.string(forKey: Keys.defaultExportFormat) ?? "") ?? .png
        self.autoSaveCaptures = defaults.object(forKey: Keys.autoSaveCaptures) as? Bool ?? false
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
        let storedAge = defaults.object(forKey: Keys.historyMaxAgeDays) as? Int ?? 0
        self.historyMaxAgeDays = Self.supportedHistoryMaxAgeDays.contains(storedAge) ? storedAge : 0
        let storedGB = defaults.object(forKey: Keys.historyMaxStorageGB) as? Int ?? 0
        self.historyMaxStorageGB = Self.supportedHistoryMaxStorageGB.contains(storedGB) ? storedGB : 0
        self.enableURLSchemeCommands = defaults.object(forKey: Keys.enableURLSchemeCommands) as? Bool ?? true

        self.captureShortcut = Self.loadShortcut(key: Keys.captureShortcut, defaults: defaults) ?? Self.defaultCaptureShortcut
    }

    private static let shortcutEncoder = JSONEncoder()
    private static let shortcutDecoder = JSONDecoder()

    /// Проверяет, совпадает ли сочетание со штатными шорткатами скриншотов macOS (⌘⇧3, ⌘⇧4, ⌘⇧5)
    public static func isSystemScreenshotShortcut(_ shortcut: ShortcutKey) -> Bool {
        let mod = UInt32(cmdKey | shiftKey)
        guard shortcut.modifiers == mod else { return false }
        let code = Int(shortcut.keyCode)
        return code == kVK_ANSI_3 || code == kVK_ANSI_4 || code == kVK_ANSI_5
    }

    private func saveShortcut(_ shortcut: ShortcutKey, key: String) {
        if let data = try? Self.shortcutEncoder.encode(shortcut) {
            defaults.set(data, forKey: key)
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
}
