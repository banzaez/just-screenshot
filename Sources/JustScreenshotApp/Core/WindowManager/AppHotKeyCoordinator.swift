import Foundation

/// Одна постоянная комбинация. Escape регистрируется отдельно на время выбора.
@MainActor
final class AppHotKeyCoordinator {
    private weak var windowManager: AppWindowManager?
    private let captureID: UInt32 = 7

    init(windowManager: AppWindowManager) {
        self.windowManager = windowManager
    }

    func reload() {
        GlobalHotKeyManager.shared.unregister(id: captureID)
        setup()
    }

    func setup() {
        let key = AppSettings.shared.captureShortcut
        GlobalHotKeyManager.shared.register(
            id: captureID, keyCode: key.keyCode, modifiers: key.modifiers
        ) { [weak windowManager] in
            windowManager?.toggleCapturePalette()
        }
    }
}
