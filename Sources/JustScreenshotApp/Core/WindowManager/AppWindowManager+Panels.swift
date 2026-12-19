import AppKit
import SwiftUI

extension AppWindowManager {
    // MARK: - История

    func makeGlassWindow<Content: View>(
        contentRect: NSRect,
        title: String,
        minSize: NSSize,
        rootView: Content
    ) -> NSWindow {
        let window = NSWindow(
            contentRect: contentRect,
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.minSize = minSize
        window.contentView = NSHostingView(rootView: rootView)
        return window
    }

    public func showHistory() {
        if let existing = historyWindow {
            history.pruneMissingFiles()
            existing.bringToFront()
            return
        }
        let view = HistoryWindowView(
            onEdit: { [weak self] entry in self?.editHistoryEntry(entry) },
            onPin: { [weak self] entry in
                guard let self, entry.kind == .image, let img = self.history.image(for: entry) else { return }
                self.pin(image: img, id: entry.id)
            },
            onCopy: { [weak self] entry in
                self?.history.copyToClipboard(entry)
            }
        )
        let window = makeGlassWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 620),
            title: L("history.title"),
            minSize: NSSize(width: 720, height: 460),
            rootView: view
        )
        window.center()

        let managed = ManagedWindow(window: window) { [weak self] _ in self?.historyWindow = nil }
        historyWindow = managed
        managed.bringToFront()
    }

    public func editHistoryEntry(_ entry: HistoryEntry) {
        switch entry.kind {
        case .image:
            guard let image = history.image(for: entry) else {
                history.pruneMissingFiles()
                return
            }
            openAnnotationEditor(item: CapturedItem(id: entry.id, image: image, timestamp: entry.date, rect: .zero))
        case .video:
            let url = history.fileURL(for: entry)
            guard FileManager.default.fileExists(atPath: url.path) else {
                history.pruneMissingFiles()
                return
            }
            openVideoEditor(videoURL: url)
        }
    }

    // MARK: - Настройки

    public func showSettings() {
        if let existing = settingsWindow {
            existing.bringToFront()
            return
        }
        let view = SettingsWindowView()
        let window = makeGlassWindow(
            contentRect: NSRect(x: 0, y: 0, width: 660, height: 720),
            title: L("settings.title"),
            minSize: NSSize(width: 620, height: 620),
            rootView: view
        )
        window.center()

        let managed = ManagedWindow(window: window) { [weak self] _ in self?.settingsWindow = nil }
        settingsWindow = managed
        managed.bringToFront()
    }

    // MARK: - Онбординг первого запуска

    public func showOnboardingIfNeeded() {
        guard !AppSettings.shared.hasCompletedOnboarding else { return }
        showOnboarding()
    }

    public func showOnboarding() {
        if let existing = onboardingWindow {
            existing.bringToFront()
            return
        }
        let view = OnboardingWindowView { [weak self] in
            guard let self else { return }
            let managed = self.onboardingWindow
            self.onboardingWindow = nil
            managed?.closeSilently(runOnClose: false)
        }
        let window = makeGlassWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 560),
            title: L("onboarding.title"),
            minSize: NSSize(width: 580, height: 500),
            rootView: view
        )
        window.center()

        let managed = ManagedWindow(window: window) { [weak self] _ in
            self?.onboardingWindow = nil
        }
        onboardingWindow = managed
        managed.bringToFront()
    }

    // MARK: - Открыть изображение / из буфера

    public func openImageFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let image = NSImage(contentsOf: url),
                  image.size.width > 0,
                  image.size.height > 0 else { continue }
            openAnnotationEditor(item: CapturedItem(image: image, rect: .zero))
        }
    }

    public func openImageFromClipboard() {
        guard let image = NSImage(pasteboard: .general),
              image.size.width > 0,
              image.size.height > 0 else {
            NSSound.beep()
            return
        }
        openAnnotationEditor(item: CapturedItem(image: image, rect: .zero))
    }
}
