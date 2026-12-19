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

    public var allGranted: Bool {
        if #available(macOS 15.0, *) {
            return screenRecordingGranted && accessibilityGranted && microphoneGranted
        }
        return screenRecordingGranted && accessibilityGranted
    }

    public var grantedCount: Int {
        var count = (screenRecordingGranted ? 1 : 0) + (accessibilityGranted ? 1 : 0)
        if #available(macOS 15.0, *), microphoneGranted {
            count += 1
        }
        return count
    }

    public var totalCount: Int {
        if #available(macOS 15.0, *) {
            return 3
        }
        return 2
    }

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
