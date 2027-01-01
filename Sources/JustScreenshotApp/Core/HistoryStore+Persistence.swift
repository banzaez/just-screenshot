import Cocoa
import AVFoundation
import ImageIO
import Observation
import UniformTypeIdentifiers

extension HistoryStore {
    func loadIndex() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoded = try JSONDecoder().decode([HistoryEntry].self, from: data)
            let dropped = decoded.filter { !shouldKeep($0) }
            entries = decoded.filter { shouldKeep($0) }
            if !dropped.isEmpty {
                let orphanSidecars = dropped
                    .filter { $0.externalFilePath == nil && $0.kind == .image }
                    .flatMap { companionImageURLs(forImageURL: fileURL(for: $0)) }
                removeURLsInBackground(orphanSidecars)
                saveIndex()
            }
        } catch {
            AppLogger.history.error("Failed to load history index; backing up corrupt file: \(error.localizedDescription, privacy: .public)")
            let backupURL = indexURL.appendingPathExtension("corrupt")
            try? fm.removeItem(at: backupURL)
            try? fm.moveItem(at: indexURL, to: backupURL)
            entries = []
        }
    }

    func shouldKeep(_ entry: HistoryEntry) -> Bool {
        let url = fileURL(for: entry)
        if FileManager.default.fileExists(atPath: url.path) { return true }
        // Отключённый том не означает, что видео удалено.
        return entry.externalFilePath != nil && !FileManager.default.isReadableFile(atPath: url.deletingLastPathComponent().path)
    }


    /// Перепроверяет наличие файлов на диске (пропускает записи с незавершённой фоновой записью PNG)
    public func pruneMissingFiles() {
        var valid: [HistoryEntry] = []
        var orphanedSidecars: [URL] = []
        for entry in entries {
            if pendingImageWrites[entry.id] != nil || shouldKeep(entry) {
                valid.append(entry)
            } else if entry.externalFilePath == nil && entry.kind == .image {
                orphanedSidecars.append(contentsOf: companionImageURLs(forImageURL: fileURL(for: entry)))
            }
        }
        if !orphanedSidecars.isEmpty {
            removeURLsInBackground(orphanedSidecars)
        }
        if valid.count != entries.count {
            entries = valid
            saveIndex()
        }
    }

    func saveIndex() {
        let currentEntries = self.entries
        let url = self.indexURL
        let queue = self.indexWriteQueue
        saveIndexTask?.cancel()
        saveIndexTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            Self.writeIndexSynchronously(currentEntries, to: url, on: queue)
        }
    }

    /// Синхронная сериализованная запись index.json и сброс незавершённых PNG-записей на диск при выходе
    public func flushPendingWrites() {
        saveIndexTask?.cancel()
        saveIndexTask = nil

        if !pendingImageWrites.isEmpty {
            let pendingSnapshot = pendingImageWrites
            pendingImageWrites.removeAll()
            for (id, pending) in pendingSnapshot {
                pending.task.cancel()
                do {
                    let payload = ImageBundleWritePayload(
                        cgImage: pending.cgImage,
                        preencodedPNG: pending.preencodedPNG,
                        url: pending.url,
                        sourceCGImage: pending.sourceCGImage,
                        sourceURL: pending.sourceURL,
                        editorState: pending.editorState,
                        editsURL: pending.editsURL
                    )
                    try Self.writeImageBundle(payload, on: imageWriteQueue, checkCancellation: false)
                } catch {
                    AppLogger.history.error("Failed to flush pending PNG \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    restoreAfterWriteFailure(id: id, pending: pending)
                }
            }
        }

        let currentEntries = self.entries
        let url = self.indexURL
        Self.writeIndexSynchronously(currentEntries, to: url, on: indexWriteQueue)

        if !pendingDeletes.isEmpty {
            let deletesSnapshot = pendingDeletes
            pendingDeletes.removeAll()
            for (id, pending) in deletesSnapshot {
                pending.task.cancel()
                commitDelete(entry: pending.entry, id: id, files: pending.files, synchronous: true)
            }
        }
    }

    nonisolated static func writeIndexSynchronously(
        _ entries: [HistoryEntry],
        to url: URL,
        on queue: DispatchQueue
    ) {
        queue.sync {
            do {
                let data = try JSONEncoder().encode(entries)
                try data.write(to: url, options: .atomic)
            } catch {
                AppLogger.history.error("Failed to save history index: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Добавление снимка в историю (новые — в начале) с фоновым кодированием/записью PNG без блокировки MainActor

    /// Подсчитывает суммарный размер файлов истории на диске (основные файлы и companion-файлы изображений)
    public func calculateTotalStorageBytes() async -> Int64 {
        let urls: [URL] = entries.flatMap { entry -> [URL] in
            let primary = fileURL(for: entry)
            return entry.kind == .image
                ? [primary] + companionImageURLs(forImageURL: primary)
                : [primary]
        }
        return await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for url in urls {
                if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize {
                    total += Int64(size)
                }
            }
            return total
        }.value
    }

    /// Применяет политику хранения истории по возрасту (в днях) и объёму (в байтах).
    /// Избранные записи (`isFavorite`) всегда защищены от автоочистки; внешние видео на диске не удаляются.
    public func enforceRetentionPolicy(
        maxAgeDays: Int? = nil,
        maxStorageBytes: Int64? = nil,
        now: Date = Date()
    ) async {
        let ageDays = maxAgeDays ?? AppSettings.shared.historyMaxAgeDays
        let sizeLimit: Int64 = maxStorageBytes ?? (
            AppSettings.shared.historyMaxStorageGB > 0
                ? Int64(AppSettings.shared.historyMaxStorageGB) * 1_073_741_824
                : 0
        )
        guard ageDays > 0 || sizeLimit > 0 else { return }

        var removedAny = false

        func evictEntry(_ evicted: HistoryEntry) {
            pendingImageWrites.removeValue(forKey: evicted.id)?.task.cancel()
            inFlightThumbnails.removeValue(forKey: evicted.id)?.cancel()
            ocrTasks.removeValue(forKey: evicted.id)?.cancel()
            thumbnails.removeObject(forKey: evicted.id as NSUUID)
            if evicted.externalFilePath == nil {
                let primaryURL = fileURL(for: evicted)
                let urls = evicted.kind == .image
                    ? [primaryURL] + companionImageURLs(forImageURL: primaryURL)
                    : [primaryURL]
                removeURLsInBackground(urls)
            }
            removedAny = true
        }

        if ageDays > 0 {
            let cutoff = now.addingTimeInterval(-TimeInterval(ageDays) * 86_400)
            let expiredIDs = Set(entries.filter { !$0.isFavorite && $0.date < cutoff }.map(\.id))
            if !expiredIDs.isEmpty {
                let expired = entries.filter { expiredIDs.contains($0.id) }
                entries.removeAll { expiredIDs.contains($0.id) }
                for item in expired {
                    evictEntry(item)
                }
            }
        }

        if sizeLimit > 0 {
            // Квота хранилища учитывает только внутренние файлы истории (внешние видео на диске не удаляются).
            let internalEntries = entries.filter { $0.externalFilePath == nil }
            let itemsWithURLs: [(UUID, [URL])] = internalEntries.map { entry in
                let primary = fileURL(for: entry)
                let urls = entry.kind == .image
                    ? [primary] + companionImageURLs(forImageURL: primary)
                    : [primary]
                return (entry.id, urls)
            }
            let sizeMap: [UUID: Int64] = await Task.detached(priority: .utility) {
                var result: [UUID: Int64] = [:]
                for (id, urls) in itemsWithURLs {
                    var entryBytes: Int64 = 0
                    for url in urls {
                        if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                           let size = values.fileSize {
                            entryBytes += Int64(size)
                        }
                    }
                    result[id] = entryBytes
                }
                return result
            }.value

            var totalBytes = entries.reduce(Int64(0)) { sum, entry in
                guard entry.externalFilePath == nil else { return sum }
                return sum + (sizeMap[entry.id] ?? 0)
            }
            while totalBytes > sizeLimit,
                  let evictIndex = entries.lastIndex(where: { !$0.isFavorite && $0.externalFilePath == nil }) {
                let evicted = entries.remove(at: evictIndex)
                totalBytes -= (sizeMap[evicted.id] ?? 0)
                evictEntry(evicted)
            }
        }

        if removedAny {
            saveIndex()
        }
    }

}
