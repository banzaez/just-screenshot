import AppKit
import SwiftUI

extension AppWindowManager {
    // MARK: - Редакторы (скриншоты и видео)

    public func openAnnotationEditor(item: CapturedItem) {
        if let existing = editors[item.id] {
            existing.bringToFront()
            return
        }

        let id = item.id
        let restored = history.loadEditorSource(forID: id)
        let effectiveItem = restored.map {
            CapturedItem(id: id, image: $0.image, timestamp: item.timestamp, rect: item.rect)
        } ?? item
        let model = AnnotationEditorModel(capturedItem: effectiveItem, restoredState: restored?.state)
        let view = AnnotationEditorWindowView(
            model: model,
            onSave: { [weak self] exportImage, historyImage in
                if ImageExporter.saveImageWithDialog(exportImage, defaultName: "Annotated") {
                    self?.saveEditorToHistory(finalImage: historyImage, model: model)
                }
            },
            onSaveToHistory: { [weak self] finalImage in
                self?.saveEditorToHistory(finalImage: finalImage, model: model)
            },
            onImageSizeChange: { [weak self] newSize in
                self?.editors[id]?.window.title = L("editor.title", Int(newSize.width), Int(newSize.height))
            },
            onDelete: { [weak self] in
                self?.deleteCapturedItem(id: id)
            },
            onClose: { [weak self] in self?.closeEditor(id: id) }
        )

        let window = makeEditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 780),
            title: L("editor.title", Int(model.currentBaseImage.size.width), Int(model.currentBaseImage.size.height)),
            minSize: NSSize(width: 900, height: 560),
            rootView: view,
            resetCascade: editors.isEmpty && videoEditors.isEmpty
        )

        let managed = ManagedWindow(window: window) { [weak self] _ in
            model.cleanup()
            self?.editors.removeValue(forKey: id)
        }

        managed.shouldClose = { [weak self, weak window] _ in
            guard let self, let window else { return true }
            return self.confirmCloseIfNeeded(model: model, window: window)
        }

        editors[id] = managed
        managed.bringToFront()
    }

    private func saveEditorToHistory(finalImage: NSImage, model: AnnotationEditorModel) {
        history.updateImage(
            finalImage,
            for: model.capturedItem.id,
            sourceImage: model.capturedItem.image,
            editorState: model.exportEditorState()
        )
        model.markSaved()
    }

    func confirmCloseIfNeeded(model: AnnotationEditorModel, window: NSWindow) -> Bool {
        model.flushPendingEdits()
        guard model.hasUnsavedChanges else { return true }
        let finalImage = model.renderFinalImage()
        saveEditorToHistory(finalImage: finalImage, model: model)
        return true
    }

    func closeEditor(id: UUID) {
        guard let managed = editors[id] else { return }
        if managed.windowShouldClose(managed.window) {
            editors.removeValue(forKey: id)
            managed.closeSilently(runOnClose: true)
        }
    }

    func closeEditorSilently(id: UUID) {
        guard let managed = editors.removeValue(forKey: id) else { return }
        managed.closeSilently(runOnClose: true)
    }

    public func openVideoEditor(videoURL: URL, cursorTrack: CursorTrack? = nil, keystrokeTrack: KeystrokeTrack? = nil) {
        let standardizedPath = videoURL.standardizedFileURL.path
        if let existingPair = videoEditors.first(where: { $0.value.window.representedURL?.standardizedFileURL.path == standardizedPath }) {
            existingPair.value.bringToFront()
            return
        }

        let editorID = UUID()
        let resolvedTrack = cursorTrack ?? CursorTrackRecorder.loadTrack(forVideoURL: videoURL)
        let resolvedKeys = keystrokeTrack ?? KeystrokeTrackRecorder.loadTrack(forVideoURL: videoURL)
        let model = VideoEditorModel(videoURL: videoURL, cursorTrack: resolvedTrack, keystrokeTrack: resolvedKeys)
        let view = VideoEditorWindowView(
            model: model,
            onDelete: { [weak self] in
                self?.closeVideoEditor(id: editorID)
                self?.history.deleteVideo(at: videoURL)
            }
        )

        let window = makeEditorWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1140, height: 740),
            title: L("video_editor.title", videoURL.lastPathComponent),
            minSize: VideoEditorWindowView.minimumSize,
            rootView: view,
            resetCascade: editors.isEmpty && videoEditors.isEmpty
        )
        window.representedURL = videoURL

        let managed = ManagedWindow(window: window) { [weak self] _ in
            model.cleanup()
            self?.videoEditors.removeValue(forKey: editorID)
        }

        videoEditors[editorID] = managed
        managed.bringToFront()
    }

    func closeVideoEditor(id: UUID) {
        guard let managed = videoEditors.removeValue(forKey: id) else { return }
        managed.closeSilently(runOnClose: true)
    }

    private func makeEditorWindow<Content: View>(
        contentRect: NSRect,
        title: String,
        minSize: NSSize,
        rootView: Content,
        resetCascade: Bool
    ) -> NSWindow {
        let window = makeGlassWindow(
            contentRect: contentRect,
            title: title,
            minSize: minSize,
            rootView: rootView
        )

        if resetCascade {
            window.center()
            cascadePoint = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        }
        cascadePoint = window.cascadeTopLeft(from: cascadePoint)
        return window
    }
}
