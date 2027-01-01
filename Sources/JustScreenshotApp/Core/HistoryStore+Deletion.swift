import Cocoa
import AVFoundation
import ImageIO
import Observation
import UniformTypeIdentifiers

extension HistoryStore {
    /// Временно скрывает запись из истории с возможностью отменить удаление в течение `undoWindowSeconds`
    public func scheduleDelete(_ entry: HistoryEntry, undoWindowSeconds: TimeInterval = 5.0) {
        let id = entry.id
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        pendingDeletes[id]?.task.cancel()
        entries.remove(at: idx)
        let nanos = UInt64(max(0.5, undoWindowSeconds) * 1_000_000_000)
        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            guard let pending = self.pendingDeletes.removeValue(forKey: id) else { return }
            self.commitDelete(entry: pending.entry, id: id, files: pending.files)
        }
        let files = entry.externalFilePath == nil ? [] : externalFilesForEntry(entry).compactMap(FileSnapshot.init)
        pendingDeletes[id] = PendingDelete(entry: entry, index: idx, files: files, task: task)
    }

    /// Отменяет отложенное удаление и возвращает запись на прежнюю позицию
    public func undoDelete(id: UUID) {
        guard let pending = pendingDeletes.removeValue(forKey: id) else { return }
        pending.task.cancel()
        guard !entries.contains(where: { $0.id == id }) else { return }
        let targetIndex = min(pending.index, entries.count)
        entries.insert(pending.entry, at: targetIndex)
        saveIndex()
    }

    public func delete(_ entry: HistoryEntry) {
        delete(id: entry.id)
    }

    public func delete(id: UUID) {
        if let pending = pendingDeletes.removeValue(forKey: id) {
            pending.task.cancel()
            commitDelete(entry: pending.entry, id: id, files: pending.files)
            return
        }

        let matching = entries.filter { $0.id == id }
        entries.removeAll { $0.id == id }

        if matching.isEmpty {
            pendingImageWrites.removeValue(forKey: id)?.task.cancel()
            inFlightThumbnails.removeValue(forKey: id)?.cancel()
            ocrTasks.removeValue(forKey: id)?.cancel()
            thumbnails.removeObject(forKey: id as NSUUID)
            let fallbackPNG = directory.appendingPathComponent("\(id.uuidString).png")
            Self.trashURLsInBackground([fallbackPNG] + companionImageURLs(forImageURL: fallbackPNG))
            saveIndex()
        } else {
            for item in matching {
                commitDelete(entry: item, id: id)
            }
        }
    }

    func commitDelete(entry: HistoryEntry, id: UUID, files: [FileSnapshot]? = nil, synchronous: Bool = false) {
        pendingImageWrites.removeValue(forKey: id)?.task.cancel()
        inFlightThumbnails.removeValue(forKey: id)?.cancel()
        ocrTasks.removeValue(forKey: id)?.cancel()
        thumbnails.removeObject(forKey: id as NSUUID)

        let urls: [URL]
        let snapshots: [FileSnapshot]?
        if entry.externalFilePath == nil {
            let primaryURL = fileURL(for: entry)
            urls = entry.kind == .image
                ? [primaryURL] + companionImageURLs(forImageURL: primaryURL)
                : [primaryURL]
            snapshots = nil
        } else {
            urls = externalFilesForEntry(entry)
            snapshots = files
        }

        if synchronous {
            Self.deleteURLsSynchronously(urls, trash: true, snapshots: snapshots)
        } else {
            trashURLsInBackground(urls, snapshots: snapshots)
            saveIndex()
        }
    }

    /// Удаление видео из истории и перемещение файла в Корзину
    public func deleteVideo(at videoURL: URL) {
        let targetPath = videoURL.standardizedFileURL.path
        let matching = entries.filter { fileURL(for: $0).standardizedFileURL.path == targetPath }
        if matching.isEmpty {
            let trackURL = CursorTrackRecorder.companionTrackURL(for: videoURL)
            let keysURL = KeystrokeTrackRecorder.companionTrackURL(for: videoURL)
            let editsURL = VideoEditorStateStore.companionEditsURL(for: videoURL)
            trashURLsInBackground([videoURL, trackURL, keysURL, editsURL])
        } else {
            for item in matching {
                delete(id: item.id)
            }
        }
    }

    /// Очистка истории: внутренние PNG удаляются, а внешние видеозаписи пользователя на диске НЕ затрагиваются
    public func clear() {
        let hidden = pendingDeletes.values.map(\.entry)
        for pending in pendingDeletes.values { pending.task.cancel() }
        pendingDeletes.removeAll()
        for (_, pending) in pendingImageWrites {
            pending.task.cancel()
        }
        pendingImageWrites.removeAll()
        for (_, task) in inFlightThumbnails {
            task.cancel()
        }
        inFlightThumbnails.removeAll()
        for (_, task) in ocrTasks {
            task.cancel()
        }
        ocrTasks.removeAll()

        let internalURLs = (entries + hidden)
            .filter { $0.externalFilePath == nil }
            .flatMap { entry -> [URL] in
                let primaryURL = fileURL(for: entry)
                return entry.kind == .image
                    ? [primaryURL] + companionImageURLs(forImageURL: primaryURL)
                    : [primaryURL]
            }
        Self.removeURLsInBackground(internalURLs, on: imageWriteQueue)
        entries.removeAll()
        thumbnails.removeAllObjects()
        saveIndex()
    }

    private func externalFilesForEntry(_ entry: HistoryEntry) -> [URL] {
        let url = fileURL(for: entry)
        if entry.kind == .video {
            return [
                url,
                CursorTrackRecorder.companionTrackURL(for: url),
                KeystrokeTrackRecorder.companionTrackURL(for: url),
                VideoEditorStateStore.companionEditsURL(for: url)
            ]
        }
        return [url]
    }

    func removeURLsInBackground(_ urls: [URL]) {
        Self.removeURLsInBackground(urls, on: imageWriteQueue)
    }

    nonisolated static func removeURLsInBackground(_ urls: [URL], on queue: DispatchQueue) {
        guard !urls.isEmpty else { return }
        queue.async {
            deleteURLsSynchronously(urls, trash: false, snapshots: nil)
        }
    }

    private func trashURLsInBackground(_ urls: [URL], snapshots: [FileSnapshot]? = nil) {
        let queue = imageWriteQueue
        queue.async {
            Self.deleteURLsSynchronously(urls, trash: true, snapshots: snapshots)
        }
    }

    private nonisolated static func trashURLsInBackground(_ urls: [URL], snapshots: [FileSnapshot]? = nil) {
        guard !urls.isEmpty else { return }
        Task.detached(priority: .utility) {
            deleteURLsSynchronously(urls, trash: true, snapshots: snapshots)
        }
    }

    nonisolated static func deleteURLsSynchronously(_ urls: [URL], trash: Bool, snapshots: [FileSnapshot]?) {
        let fm = FileManager.default
        if let snapshots {
            // Удаляем только те файлы, которые не изменились с момента snapshot (даже если основной файл уже удалён снаружи)
            for file in snapshots where file.isCurrent {
                let url = file.url
                if trash {
                    do {
                        try fm.trashItem(at: url, resultingItemURL: nil)
                    } catch {
                        AppLogger.history.error("Failed to trash file \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    }
                } else {
                    try? fm.removeItem(at: url)
                }
            }
            return
        }

        for url in urls where fm.fileExists(atPath: url.path) {
            if trash {
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                } catch {
                    AppLogger.history.error("Failed to trash file \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            } else {
                try? fm.removeItem(at: url)
            }
        }
    }
}
