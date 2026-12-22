import AppKit
import ApplicationServices
import AVFoundation
import Foundation
import Observation

/// Наблюдатель за системными разрешениями macOS (Запись экрана, Универсальный доступ и Микрофон).
@MainActor
@Observable
public final class PermissionsMonitor {
    public static let shared = PermissionsMonitor()

    public private(set) var screenRecordingGranted: Bool
    public private(set) var accessibilityGranted: Bool
    public private(set) var microphoneGranted: Bool

    public struct StatusSummary: Equatable, Sendable {
        public let grantedCount: Int
        public let totalCount: Int
        public let allGranted: Bool
    }

    nonisolated public static func statusSummary(
        screenRecording: Bool,
        accessibility: Bool,
        microphone: Bool,
        includesMicrophone: Bool
    ) -> StatusSummary {
        let grantedCount = (screenRecording ? 1 : 0)
            + (accessibility ? 1 : 0)
            + ((includesMicrophone && microphone) ? 1 : 0)
        let totalCount = includesMicrophone ? 3 : 2
        return StatusSummary(
            grantedCount: grantedCount,
            totalCount: totalCount,
            allGranted: grantedCount == totalCount
        )
    }

    private var includesMicrophoneInSummary: Bool {
        if #available(macOS 15.0, *) {
            return true
        }
        return false
    }

    public var statusSummary: StatusSummary {
        Self.statusSummary(
            screenRecording: screenRecordingGranted,
            accessibility: accessibilityGranted,
            microphone: microphoneGranted,
            includesMicrophone: includesMicrophoneInSummary
        )
    }

    public var allGranted: Bool { statusSummary.allGranted }

    public var grantedCount: Int { statusSummary.grantedCount }

    public var totalCount: Int { statusSummary.totalCount }

    @ObservationIgnored
    nonisolated(unsafe) private var activationObserver: NSObjectProtocol?

    private init() {
        self.screenRecordingGranted = CGPreflightScreenCaptureAccess()
        self.accessibilityGranted = AXIsProcessTrusted()
        self.microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized

        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.refresh()
            }
        }
    }

    deinit {
        if let activationObserver {
            NotificationCenter.default.removeObserver(activationObserver)
        }
    }

    /// Обновляет статусы разрешений из системы только при реальном изменении (без лишних redraw)
    public func refresh() {
        let newScreen = CGPreflightScreenCaptureAccess()
        if newScreen != screenRecordingGranted {
            screenRecordingGranted = newScreen
        }

        let newAccessibility = AXIsProcessTrusted()
        if newAccessibility != accessibilityGranted {
            accessibilityGranted = newAccessibility
            GlobalHotKeyManager.shared.handleAccessibilityStatusChanged(trusted: newAccessibility)
        } else if newAccessibility && !GlobalHotKeyManager.shared.isEventTapActive {
            GlobalHotKeyManager.shared.ensureEventTapIfTrusted()
        }

        let newMicrophone = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        if newMicrophone != microphoneGranted {
            microphoneGranted = newMicrophone
        }
    }

    /// Запрашивает разрешение на запись экрана и открывает соответствующий раздел Системных настроек
    public func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        ScreenCaptureService.shared.openSystemSettings()
        refresh()
    }

    /// Запрашивает разрешение «Универсальный доступ» и открывает Системные настройки при необходимости
    public func requestAccessibility() {
        _ = AccessibilityPermissionHelper.requestAccess(openSettings: true)
        refresh()
    }

    /// Запрашивает доступ к микрофону или открывает Системные настройки, если доступ ранее запрещён
    public func requestMicrophone() {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refresh()
                }
            }
        case .denied, .restricted:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        case .authorized:
            refresh()
        @unknown default:
            refresh()
        }
    }

    /// Безопасный перезапуск приложения: завершает текущий экземпляр только при успешном запуске нового
    public func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: configuration) { app, error in
            Task { @MainActor in
                if let error {
                    AppLogger.general.error("Failed to relaunch app: \(error.localizedDescription, privacy: .public)")
                    return
                }
                if app != nil {
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
