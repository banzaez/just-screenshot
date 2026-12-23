import AppKit
import AVFoundation
import ImageIO
import Observation
import UniformTypeIdentifiers

/// Тип медиафайла в истории
public enum HistoryMediaKind: String, Codable, Hashable, Sendable {
    case image
    case video
}

/// Запись истории снимков и видеозаписей
public struct HistoryEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let date: Date
    public let width: Int
    public let height: Int
    public let kind: HistoryMediaKind
    public let duration: Double?
    public let externalFilePath: String?
    let pointSize: CGSize?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        width: Int,
        height: Int,
        kind: HistoryMediaKind = .image,
        duration: Double? = nil,
        externalFilePath: String? = nil,
        pointSize: CGSize? = nil
    ) {
        self.id = id
        self.date = date
        self.width = width
        self.height = height
        self.kind = kind
        self.duration = duration
        self.externalFilePath = externalFilePath
        self.pointSize = pointSize
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, width, height, kind, duration, externalFilePath, pointSize
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(UUID.self, forKey: .id)
        self.date = try container.decode(Date.self, forKey: .date)
        self.width = try container.decode(Int.self, forKey: .width)
        self.height = try container.decode(Int.self, forKey: .height)
        self.kind = try container.decodeIfPresent(HistoryMediaKind.self, forKey: .kind) ?? .image
        self.duration = try container.decodeIfPresent(Double.self, forKey: .duration)
        self.pointSize = try container.decodeIfPresent(CGSize.self, forKey: .pointSize)
        self.externalFilePath = try container.decodeIfPresent(String.self, forKey: .externalFilePath)
    }
}

/// Хранилище истории: PNG-снимки, ссылки на MP4-видеозаписи + index.json
@Observable
@MainActor
public final class HistoryStore {
    public static let shared = HistoryStore()

    public private(set) var entries: [HistoryEntry] = []

    private struct PendingImageWrite {
        let token: UUID
        let previous: HistoryEntry?
        let image: NSImage
        let cgImage: CGImage
        let preencodedPNG: Data?
        let url: URL
        let task: Task<Void, Never>
    }

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let indexURL: URL
    @ObservationIgnored private let maxEntries = 300
    @ObservationIgnored private let thumbnails = NSCache<NSUUID, NSImage>()
    @ObservationIgnored private var pendingImageWrites: [UUID: PendingImageWrite] = [:]
    @ObservationIgnored private var inFlightThumbnails: [UUID: Task<NSImage?, Never>] = [:]
    struct FileSnapshot: Sendable, Equatable {
        let url: URL
        let device: UInt64
        let inode: UInt64
        let modified: Date
        let size: UInt64

        init?(_ url: URL) {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let device = attrs[.systemNumber] as? NSNumber,
                  let inode = attrs[.systemFileNumber] as? NSNumber,
                  let modified = attrs[.modificationDate] as? Date,
                  let size = attrs[.size] as? NSNumber else { return nil }
            self.url = url
            self.device = device.uint64Value
            self.inode = inode.uint64Value
            self.modified = modified
            self.size = size.uint64Value
        }

        var isCurrent: Bool { Self(url) == self }
    }

    private struct PendingDelete {
        let entry: HistoryEntry
        let index: Int
        let files: [FileSnapshot]
        let task: Task<Void, Never>
    }
    @ObservationIgnored private var pendingDeletes: [UUID: PendingDelete] = [:]
    @ObservationIgnored private var saveIndexTask: Task<Void, Never>?
    @ObservationIgnored private let imageWriteQueue = DispatchQueue(label: "com.justscreenshot.history.images")
    @ObservationIgnored private let indexWriteQueue = DispatchQueue(label: "com.justscreenshot.history.index")
    @ObservationIgnored nonisolated(unsafe) private var terminateObserver: NSObjectProtocol?

    internal init(directory: URL? = nil, observeTermination: Bool = true) {
        if let directory {
            self.directory = directory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.directory = base.appendingPathComponent("JustScreenshot/History", isDirectory: true)
        }
        self.indexURL = self.directory.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        thumbnails.countLimit = 200
        thumbnails.totalCostLimit = 64 * 1024 * 1024 // 64 MB лимит для миниатюр
        loadIndex()

        if observeTermination {
            terminateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.flushPendingWrites()
                }
            }
        }
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
    }

    public func fileURL(for entry: HistoryEntry) -> URL {
        if let externalPath = entry.externalFilePath, !externalPath.isEmpty {
            return URL(fileURLWithPath: externalPath)
        }
        let ext = entry.kind == .video ? "mp4" : "png"
        return directory.appendingPathComponent("\(entry.id.uuidString).\(ext)")
    }

    private func loadIndex() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoded = try JSONDecoder().decode([HistoryEntry].self, from: data)
            entries = decoded.filter { shouldKeep($0) }
        } catch {
            AppLogger.history.error("Failed to load history index; backing up corrupt file: \(error.localizedDescription, privacy: .public)")
            let backupURL = indexURL.appendingPathExtension("corrupt")
            try? fm.removeItem(at: backupURL)
            try? fm.moveItem(at: indexURL, to: backupURL)
            entries = []
        }
    }

    private func shouldKeep(_ entry: HistoryEntry) -> Bool {
        let url = fileURL(for: entry)
        if FileManager.default.fileExists(atPath: url.path) { return true }
        // Отключённый том не означает, что видео удалено.
        return entry.externalFilePath != nil && !FileManager.default.isReadableFile(atPath: url.deletingLastPathComponent().path)
    }

    /// Перепроверяет наличие файлов на диске (пропускает записи с незавершённой фоновой записью PNG)
    public func pruneMissingFiles() {
        let valid = entries.filter { entry in
            if pendingImageWrites[entry.id] != nil { return true }
            return shouldKeep(entry)
        }
        if valid.count != entries.count {
            entries = valid
            saveIndex()
        }
    }

    private func saveIndex() {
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
                    guard let data = pending.preencodedPNG ?? ImageExporter.pngData(from: pending.cgImage) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    try imageWriteQueue.sync { try data.write(to: pending.url, options: .atomic) }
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
                commitDelete(entry: pending.entry, id: id, files: pending.files)
            }
        }
    }

    nonisolated private static func writeIndexSynchronously(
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
    @discardableResult
    public func add(_ image: NSImage, id: UUID = UUID(), preencodedPNG: Data? = nil) -> HistoryEntry? {
        guard let cgImage = ImageExporter.cgImage(from: image) else { return nil }
        let entry = HistoryEntry(
            id: id,
            date: Date(),
            width: cgImage.width,
            height: cgImage.height,
            kind: .image,
            pointSize: image.size
        )
        let url = fileURL(for: entry)

        // Легковесная миниатюра (<0.5 МБ вместо 40–60 МБ оригинала в RAM)
        let thumb = Self.makeThumbnail(from: cgImage)
        let cost = max(1, Int(thumb.size.width * thumb.size.height * 4))
        thumbnails.setObject(thumb, forKey: id as NSUUID, cost: cost)

        let previous: HistoryEntry?
        if let pending = pendingImageWrites[id] {
            pending.task.cancel()
            previous = pending.previous
        } else {
            previous = entries.first { $0.id == id }
        }
        let queue = imageWriteQueue
        let writeToken = UUID()
        let writeTask = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                guard let data = preencodedPNG ?? ImageExporter.pngData(from: cgImage) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try queue.sync {
                    try Task.checkCancellation()
                    try data.write(to: url, options: .atomic)
                }
                await self?.completeWrite(id: id, token: writeToken, success: true)
            } catch is CancellationError {
                return
            } catch {
                AppLogger.history.error("Failed to write history PNG \(id.uuidString, privacy: .public): \(error.localizedDescription, privacy: .public)")
                await self?.completeWrite(id: id, token: writeToken, success: false)
            }
        }
        pendingImageWrites[id] = PendingImageWrite(
            token: writeToken,
            previous: previous,
            image: image,
            cgImage: cgImage,
            preencodedPNG: preencodedPNG,
            url: url,
            task: writeTask
        )

        insertAndTrim(entry)
        return entry
    }

    private func completeWrite(id: UUID, token: UUID, success: Bool) {
        guard let pending = pendingImageWrites[id], pending.token == token else { return }
        pendingImageWrites.removeValue(forKey: id)
        if !success {
            restoreAfterWriteFailure(id: id, pending: pending)
            saveIndex()
        }
    }

    private func restoreAfterWriteFailure(id: UUID, pending: PendingImageWrite) {
        thumbnails.removeObject(forKey: id as NSUUID)
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        if let previous = pending.previous, FileManager.default.fileExists(atPath: pending.url.path) {
            entries[index] = previous
        } else {
            entries.remove(at: index)
        }
    }

    /// Обновляет существующую запись изображения на месте (без создания дубликата в истории)
    @discardableResult
    public func updateImage(_ image: NSImage, for id: UUID, preencodedPNG: Data? = nil) -> HistoryEntry? {
        return add(image, id: id, preencodedPNG: preencodedPNG)
    }

    /// Проверяет, существует ли запись с заданным id в истории
    public func contains(id: UUID) -> Bool {
        entries.contains(where: { $0.id == id })
    }

    /// Ожидание завершения фоновой записи конкретного снимка (для тестов и немедленного drag/export)
    internal func waitForPendingWrite(id: UUID) async {
        if let task = pendingImageWrites[id]?.task {
            await task.value
        }
    }

    /// Добавление записанного или экспортированного видео в историю
    @discardableResult
    public func addVideo(
        url: URL,
        width: Int,
        height: Int,
        duration: Double,
        id: UUID = UUID()
    ) -> HistoryEntry {
        let standardizedPath = url.standardizedFileURL.path
        for (oldID, pending) in pendingDeletes where pending.entry.externalFilePath == standardizedPath {
            pending.task.cancel()
            pendingDeletes.removeValue(forKey: oldID)
            thumbnails.removeObject(forKey: oldID as NSUUID)
        }
        if let existing = entries.first(where: { fileURL(for: $0).standardizedFileURL.path == standardizedPath }) {
            thumbnails.removeObject(forKey: existing.id as NSUUID)
            entries.removeAll { $0.id == existing.id }
        }

        let entry = HistoryEntry(
            id: id,
            date: Date(),
            width: max(1, width),
            height: max(1, height),
            kind: .video,
            duration: max(0, duration),
            externalFilePath: standardizedPath
        )
        insertAndTrim(entry)
        return entry
    }

    private func insertAndTrim(_ entry: HistoryEntry) {
        pendingDeletes.removeValue(forKey: entry.id)?.task.cancel()
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)

        while entries.count > maxEntries, let last = entries.popLast() {
            pendingImageWrites.removeValue(forKey: last.id)?.task.cancel()
            thumbnails.removeObject(forKey: last.id as NSUUID)
            if last.externalFilePath == nil {
                Self.removeURLsInBackground([fileURL(for: last)])
            }
        }
        saveIndex()
    }

    /// Полное изображение для редактирования (учитывает незавершённую фоновую запись)
    public func image(for entry: HistoryEntry) -> NSImage? {
        guard entry.kind == .image else { return nil }
        if let pending = pendingImageWrites[entry.id] {
            return pending.image
        }
        guard let img = NSImage(contentsOf: fileURL(for: entry)) else { return nil }
        img.size = entry.pointSize ?? NSSize(width: entry.width, height: entry.height)
        return img
    }

    /// Асинхронная загрузка полного изображения без блокировки MainActor на больших Retina-файлах
    public func imageAsync(for entry: HistoryEntry) async -> NSImage? {
        guard entry.kind == .image else { return nil }
        if let pending = pendingImageWrites[entry.id] {
            return pending.image
        }
        let url = fileURL(for: entry)
        let targetSize = entry.pointSize ?? NSSize(width: entry.width, height: entry.height)
        let cgImage = await Task.detached(priority: .userInitiated) {
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
            return CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        }.value
        guard !Task.isCancelled, let cgImage else { return nil }
        return NSImage(cgImage: cgImage, size: targetSize)
    }

    /// Возвращает URL файла если он уже на диске, иначе nil
    public func existingFileURL(for entry: HistoryEntry) -> URL? {
        let url = fileURL(for: entry)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Мгновенное получение уже закэшированной в памяти миниатюры без I/O и задержек
    public func cachedThumbnail(for entry: HistoryEntry) -> NSImage? {
        thumbnails.object(forKey: entry.id as NSUUID)
    }

    /// Асинхронная загрузка миниатюры с дедупликацией параллельных запросов
    public func thumbnailAsync(for entry: HistoryEntry) async -> NSImage? {
        if let cached = thumbnails.object(forKey: entry.id as NSUUID) { return cached }
        if let existingTask = inFlightThumbnails[entry.id] {
            return await existingTask.value
        }

        let url = fileURL(for: entry)
        let kind = entry.kind
        let id = entry.id
        let pendingWrite = pendingImageWrites[id]?.task

        let task = Task<NSImage?, Never> {
            await pendingWrite?.value
            let cg = await Task.detached(priority: .userInitiated) {
                if kind == .video {
                    return await Self.decodeVideoThumbnailCGImage(at: url)
                } else {
                    return Self.decodeThumbnailCGImage(at: url)
                }
            }.value
            guard !Task.isCancelled, let cg else { return nil }
            let img = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            let cost = max(1, cg.width * cg.height * 4)
            self.thumbnails.setObject(img, forKey: id as NSUUID, cost: cost)
            return img
        }
        inFlightThumbnails[id] = task
        let result = await task.value
        inFlightThumbnails.removeValue(forKey: id)
        return result
    }

    nonisolated private static func makeThumbnail(from cgImage: CGImage, maxDimension: CGFloat = 560) -> NSImage {
        let w = CGFloat(cgImage.width)
        let h = CGFloat(cgImage.height)
        guard w > maxDimension || h > maxDimension else {
            return NSImage(cgImage: cgImage, size: NSSize(width: w, height: h))
        }
        let scale = maxDimension / max(w, h)
        let thumbW = max(1, Int((w * scale).rounded()))
        let thumbH = max(1, Int((h * scale).rounded()))
        // Всегда используем совместимое sRGB-пространство для CGContext, чтобы не падать на indexed/CMYK
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: thumbW,
            height: thumbH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(cgImage: cgImage, size: NSSize(width: w, height: h))
        }
        ctx.interpolationQuality = .medium
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: thumbW, height: thumbH))
        guard let thumbCG = ctx.makeImage() else {
            return NSImage(cgImage: cgImage, size: NSSize(width: w, height: h))
        }
        return NSImage(cgImage: thumbCG, size: NSSize(width: thumbW, height: thumbH))
    }

    nonisolated private static func decodeThumbnailCGImage(at url: URL) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 560,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
    }

    nonisolated private static func decodeVideoThumbnailCGImage(at url: URL) async -> CGImage? {
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 560, height: 560)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let previewTime = CMTime(seconds: 0.15, preferredTimescale: 600)
        if let result = try? await generator.image(at: previewTime) {
            return result.image
        }
        return (try? await generator.image(at: .zero))?.image
    }

    /// Копирование элемента истории в буфер обмена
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
            thumbnails.removeObject(forKey: id as NSUUID)
            let fallbackPNG = directory.appendingPathComponent("\(id.uuidString).png")
            Self.trashURLsInBackground([fallbackPNG])
            saveIndex()
        } else {
            for item in matching {
                commitDelete(entry: item, id: id)
            }
        }
    }

    private func commitDelete(entry: HistoryEntry, id: UUID, files: [FileSnapshot]? = nil) {
        pendingImageWrites.removeValue(forKey: id)?.task.cancel()
        inFlightThumbnails.removeValue(forKey: id)?.cancel()
        thumbnails.removeObject(forKey: id as NSUUID)

        if entry.externalFilePath == nil {
            Self.trashURLsInBackground([fileURL(for: entry)])
        } else {
            let urls = externalFilesForEntry(entry)
            Self.trashURLsInBackground(urls, snapshots: files)
        }
        saveIndex()
    }

    /// Удаление видео из истории и перемещение файла в Корзину
    public func deleteVideo(at videoURL: URL) {
        let targetPath = videoURL.standardizedFileURL.path
        let matching = entries.filter { fileURL(for: $0).standardizedFileURL.path == targetPath }
        if matching.isEmpty {
            let trackURL = CursorTrackRecorder.companionTrackURL(for: videoURL)
            let keysURL = KeystrokeTrackRecorder.companionTrackURL(for: videoURL)
            let editsURL = VideoEditorStateStore.companionEditsURL(for: videoURL)
            Self.trashURLsInBackground([videoURL, trackURL, keysURL, editsURL])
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

        let internalURLs = (entries + hidden)
            .filter { $0.externalFilePath == nil }
            .map { fileURL(for: $0) }
        Self.removeURLsInBackground(internalURLs)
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

    private nonisolated static func removeURLsInBackground(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            for url in urls {
                try? fm.removeItem(at: url)
            }
        }
    }

    private nonisolated static func trashURLsInBackground(_ urls: [URL], snapshots: [FileSnapshot]? = nil) {
        let files = snapshots ?? urls.compactMap(FileSnapshot.init)
        guard let primary = files.first, primary.url == urls.first else { return }
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            guard primary.isCurrent else { return }
            for file in files where file.isCurrent {
                let url = file.url
                do {
                    try fm.trashItem(at: url, resultingItemURL: nil)
                } catch {
                    AppLogger.history.error("Failed to trash file \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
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
