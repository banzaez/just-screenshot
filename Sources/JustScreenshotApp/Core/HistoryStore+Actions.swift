import Cocoa
import AVFoundation
import ImageIO
import Observation
import UniformTypeIdentifiers

extension HistoryStore {
    public func copyToClipboard(_ entry: HistoryEntry) {
        switch entry.kind {
        case .image:
            if let img = image(for: entry) {
                ImageExporter.copyToClipboard(img)
            }
        case .video:
            let url = fileURL(for: entry)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.writeObjects([url as NSURL])
        }
    }

    /// Сохранение элемента истории через диалог «Сохранить как…»
    @discardableResult
    public func saveAs(_ entry: HistoryEntry) -> Bool {
        switch entry.kind {
        case .image:
            guard let img = image(for: entry) else { return false }
            return ImageExporter.saveImageWithDialog(img)
        case .video:
            let sourceURL = fileURL(for: entry)
            guard FileManager.default.fileExists(atPath: sourceURL.path) else { return false }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.mpeg4Movie]
            panel.canCreateDirectories = true
            panel.directoryURL = ImageExporter.defaultSaveDirectoryURL()
            panel.nameFieldStringValue = sourceURL.lastPathComponent
            NSApp.activate()
            guard panel.runModal() == .OK, let destURL = panel.url else { return false }
            if destURL.standardizedFileURL == sourceURL.standardizedFileURL { return true }

            Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                let tempURL = destURL.deletingLastPathComponent()
                    .appendingPathComponent(".tmp-\(UUID().uuidString)-\(destURL.lastPathComponent)")
                do {
                    try fm.copyItem(at: sourceURL, to: tempURL)
                    _ = try fm.replaceItemAt(destURL, withItemAt: tempURL)
                } catch {
                    try? fm.removeItem(at: tempURL)
                    AppLogger.history.error("Failed to export history video copy: \(error.localizedDescription, privacy: .public)")
                    let message = error.localizedDescription
                    await MainActor.run {
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = L("video_editor.export_error")
                        alert.informativeText = message
                        alert.addButton(withTitle: L("alert.ok"))
                        NSApp.activate()
                        alert.runModal()
                    }
                }
            }
            return true
        }
    }



    public func revealInFinder(_ entry: HistoryEntry) {
        let url = fileURL(for: entry)
        guard FileManager.default.fileExists(atPath: url.path) else {
            pruneMissingFiles()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
