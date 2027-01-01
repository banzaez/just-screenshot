import Cocoa
import AVFoundation
import ImageIO
import Observation
import UniformTypeIdentifiers

extension HistoryStore {
    struct ImageBundleWritePayload: Sendable {
        let cgImage: CGImage
        let preencodedPNG: Data?
        let url: URL
        let sourceCGImage: CGImage?
        let sourceURL: URL?
        let editorState: AnnotationEditorState?
        let editsURL: URL?
    }

    nonisolated static func writeImageBundle(
        _ payload: ImageBundleWritePayload,
        on queue: DispatchQueue,
        checkCancellation: Bool
    ) throws {
        guard let data = payload.preencodedPNG ?? ImageExporter.pngData(from: payload.cgImage) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let sourcePNG: Data?
        if let sourceCG = payload.sourceCGImage,
           let sourceURL = payload.sourceURL,
           !FileManager.default.fileExists(atPath: sourceURL.path) {
            sourcePNG = ImageExporter.pngData(from: sourceCG)
        } else {
            sourcePNG = nil
        }
        let editsData: Data?
        if let state = payload.editorState {
            editsData = try JSONEncoder().encode(state)
        } else {
            editsData = nil
        }
        try queue.sync {
            if checkCancellation { try Task.checkCancellation() }
            try data.write(to: payload.url, options: .atomic)
            if let sourcePNG, let sourceURL = payload.sourceURL {
                try sourcePNG.write(to: sourceURL, options: .atomic)
            }
            if let editsData, let editsURL = payload.editsURL {
                try editsData.write(to: editsURL, options: .atomic)
            }
        }
    }


    @discardableResult
    public func add(
        _ image: NSImage,
        id: UUID = UUID(),
        preencodedPNG: Data? = nil,
        sourceImage: NSImage? = nil,
        editorState: AnnotationEditorState? = nil
    ) -> HistoryEntry? {
        guard let cgImage = ImageExporter.cgImage(from: image) else { return nil }
        let previous: HistoryEntry?
        if let pending = pendingImageWrites[id] {
            pending.task.cancel()
            previous = pending.previous
        } else {
            previous = entries.first { $0.id == id }
        }

        let currentEntry = entries.first { $0.id == id }
        let entry = HistoryEntry(
            id: id,
            date: Date(),
            width: cgImage.width,
            height: cgImage.height,
            kind: .image,
            pointSize: image.size,
            isFavorite: currentEntry?.isFavorite ?? previous?.isFavorite ?? false,
            ocrText: currentEntry?.ocrText ?? previous?.ocrText
        )
        let url = fileURL(for: entry)

        // Легковесная миниатюра (<0.5 МБ вместо 40–60 МБ оригинала в RAM)
        inFlightThumbnails.removeValue(forKey: id)?.cancel()
        let thumb = Self.makeThumbnail(from: cgImage)
        let cost = max(1, Int(thumb.size.width * thumb.size.height * 4))
        thumbnails.setObject(thumb, forKey: id as NSUUID, cost: cost)

        let sourceURL: URL?
        let editsURL: URL?
        let sourceCGImage: CGImage?
        if let sourceImage, editorState != nil {
            sourceURL = AnnotationEditorStateStore.companionSourceURL(for: url)
            editsURL = AnnotationEditorStateStore.companionEditsURL(for: url)
            sourceCGImage = ImageExporter.cgImage(from: sourceImage)
        } else {
            sourceURL = nil
            editsURL = nil
            sourceCGImage = nil
        }

        let payload = ImageBundleWritePayload(
            cgImage: cgImage,
            preencodedPNG: preencodedPNG,
            url: url,
            sourceCGImage: sourceCGImage,
            sourceURL: sourceURL,
            editorState: editorState,
            editsURL: editsURL
        )
        let queue = imageWriteQueue
        let writeToken = UUID()
        let writeTask = Task.detached(priority: .utility) { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                try Self.writeImageBundle(payload, on: queue, checkCancellation: true)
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
            pointSize: image.size,
            cgImage: cgImage,
            preencodedPNG: preencodedPNG,
            url: url,
            sourcePointSize: sourceImage?.size,
            sourceCGImage: sourceCGImage,
            sourceURL: sourceURL,
            editorState: editorState,
            editsURL: editsURL,
            task: writeTask
        )

        insertAndTrim(entry)
        if ocrIndexingEnabled {
            scheduleOCRIndexing(for: id, cgImage: cgImage)
        }
        return entry
    }

    private func scheduleOCRIndexing(for id: UUID, cgImage: CGImage) {
        ocrTasks.removeValue(forKey: id)?.cancel()
        ocrTasks[id] = Task { @MainActor [weak self] in
            let text = await TextRecognizer.recognize(in: cgImage, priority: .background)
            guard !Task.isCancelled, let self else { return }
            self.ocrTasks.removeValue(forKey: id)
            let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let truncated = normalized.isEmpty ? nil : String(normalized.prefix(4000))
            self.setOCRText(truncated, for: id)
        }
    }

    /// Переключает флаг «Избранное» для записи (избранные защищены от автоматической ротации)
    public func toggleFavorite(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].isFavorite.toggle()
        saveIndex()
    }

    /// Обновляет проиндексированный OCR-текст записи истории
    public func setOCRText(_ text: String?, for id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        guard entries[idx].ocrText != text else { return }
        entries[idx].ocrText = text
        saveIndex()
    }


    private func completeWrite(id: UUID, token: UUID, success: Bool) {
        guard let pending = pendingImageWrites[id], pending.token == token else { return }
        pendingImageWrites.removeValue(forKey: id)
        if !success {
            restoreAfterWriteFailure(id: id, pending: pending)
            saveIndex()
        }
    }

    func restoreAfterWriteFailure(id: UUID, pending: PendingImageWrite) {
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
    public func updateImage(
        _ image: NSImage,
        for id: UUID,
        preencodedPNG: Data? = nil,
        sourceImage: NSImage? = nil,
        editorState: AnnotationEditorState? = nil
    ) -> HistoryEntry? {
        return add(
            image,
            id: id,
            preencodedPNG: preencodedPNG,
            sourceImage: sourceImage,
            editorState: editorState
        )
    }

    /// Загружает чистый исходник (`.source.png`) и состояние редактора (`.edits.json`), если они сохранены
    public func loadEditorSource(forID id: UUID) -> (image: NSImage, state: AnnotationEditorState)? {
        if let pending = pendingImageWrites[id], let state = pending.editorState {
            if let sourceCG = pending.sourceCGImage {
                let size = pending.sourcePointSize ?? state.sourcePointSize
                return (NSImage(cgImage: sourceCG, size: size), state)
            }
            if let sourceURL = pending.sourceURL,
               let diskSource = Self.loadDiskSourceImage(at: sourceURL, pointSize: state.sourcePointSize) {
                return (diskSource, state)
            }
        }

        let imageURL: URL
        if let entry = entries.first(where: { $0.id == id }) {
            guard entry.kind == .image else { return nil }
            imageURL = fileURL(for: entry)
        } else {
            imageURL = directory.appendingPathComponent("\(id.uuidString).png")
        }

        guard let state = AnnotationEditorStateStore.loadState(forImageURL: imageURL) else { return nil }
        let sourceURL = AnnotationEditorStateStore.companionSourceURL(for: imageURL)
        guard let sourceImage = Self.loadDiskSourceImage(at: sourceURL, pointSize: state.sourcePointSize) else {
            return nil
        }
        return (sourceImage, state)
    }

    private static func loadDiskSourceImage(at url: URL, pointSize: CGSize) -> NSImage? {
        guard let img = NSImage(contentsOf: url) else { return nil }
        if pointSize.width > 0, pointSize.height > 0 {
            img.size = pointSize
        }
        return img
    }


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
            inFlightThumbnails.removeValue(forKey: existing.id)?.cancel()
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

        while entries.count > maxEntries {
            guard let evictIndex = entries.lastIndex(where: { !$0.isFavorite }) ?? entries.indices.last else {
                break
            }
            let evicted = entries.remove(at: evictIndex)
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
        }
        saveIndex()
    }

    /// Полное изображение для редактирования (учитывает незавершённую фоновую запись)
    public func image(for entry: HistoryEntry) -> NSImage? {
        guard entry.kind == .image else { return nil }
        if let pending = pendingImageWrites[entry.id] {
            return NSImage(cgImage: pending.cgImage, size: pending.pointSize)
        }
        guard let img = NSImage(contentsOf: fileURL(for: entry)) else { return nil }
        img.size = entry.pointSize ?? NSSize(width: entry.width, height: entry.height)
        return img
    }

    /// Асинхронная загрузка полного изображения без блокировки MainActor на больших Retina-файлах
    public func imageAsync(for entry: HistoryEntry) async -> NSImage? {
        guard entry.kind == .image else { return nil }
        if let pending = pendingImageWrites[entry.id] {
            return NSImage(cgImage: pending.cgImage, size: pending.pointSize)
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
        if inFlightThumbnails[id] == task {
            inFlightThumbnails.removeValue(forKey: id)
        }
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

}
