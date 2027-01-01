import Foundation
import AppKit

/// Команды автоматизации для URL-схемы `justscreenshot://`
public enum URLCommand: Equatable, Sendable {
    case captureArea(delaySeconds: Int)
    case captureWindow
    case captureScreen
    case captureText
    case repeatLast
    case record
    case openHistory
    case openSettings
    case editClipboard
    case togglePalette
}

/// Разбор и выполнение входящих ссылок `justscreenshot://<action>` (Raycast, Alfred, Shortcuts, CLI)
public enum URLCommandRouter {
    public static let scheme = "justscreenshot"

    public static func parse(_ url: URL) -> URLCommand? {
        guard url.scheme?.lowercased() == scheme else { return nil }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let hostAction = url.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let pathAction = url.pathComponents.first(where: { $0 != "/" && !$0.isEmpty })?.lowercased()
        let action = (hostAction?.isEmpty == false ? hostAction : pathAction) ?? ""

        switch action {
        case "capture", "area":
            let delayRaw = components?.queryItems?.first(where: { $0.name.lowercased() == "delay" })?.value
            let delay = min(30, max(0, delayRaw.flatMap(Int.init) ?? 0))
            return .captureArea(delaySeconds: delay)
        case "window":
            return .captureWindow
        case "screen", "fullscreen":
            return .captureScreen
        case "ocr", "text":
            return .captureText
        case "repeat":
            return .repeatLast
        case "record", "video":
            return .record
        case "history":
            return .openHistory
        case "settings":
            return .openSettings
        case "clipboard":
            return .editClipboard
        case "palette":
            return .togglePalette
        default:
            return nil
        }
    }

    @MainActor
    @discardableResult
    public static func handle(_ url: URL, windowManager: AppWindowManager = .shared) -> Bool {
        guard AppSettings.shared.enableURLSchemeCommands else {
            AppLogger.capture.warning("URL command ignored because URL commands are disabled.")
            return false
        }
        guard let command = parse(url) else {
            AppLogger.capture.warning("Unsupported URL command: \(url.absoluteString, privacy: .private)")
            return false
        }
        switch command {
        case .captureArea(let delay):
            windowManager.startAreaCapture(delaySeconds: delay)
        case .captureWindow:
            windowManager.startWindowCapture()
        case .captureScreen:
            windowManager.captureFullScreen()
        case .captureText:
            windowManager.startTextCapture()
        case .repeatLast:
            windowManager.repeatLastCapture()
        case .record:
            windowManager.startScreenRecording()
        case .openHistory:
            windowManager.showHistory()
        case .openSettings:
            windowManager.showSettings()
        case .editClipboard:
            windowManager.openImageFromClipboard()
        case .togglePalette:
            windowManager.toggleCapturePalette()
        }
        return true
    }
}
