import Cocoa
import UniformTypeIdentifiers
import webp

/// Утилиты для работы с изображениями и буфером обмена
public enum ImageExporter {
    @MainActor private static var lastDragCleanupDate: Date = .distantPast

    /// Возвращает настроенную папку сохранения по умолчанию, если она существует на диске
    @MainActor
    public static func defaultSaveDirectoryURL() -> URL? {
        let customPath = AppSettings.shared.defaultSaveDirectoryPath
        var isDir: ObjCBool = false
        if !customPath.isEmpty,
           FileManager.default.fileExists(atPath: customPath, isDirectory: &isDir),
           isDir.boolValue {
            return URL(fileURLWithPath: customPath, isDirectory: true)
        }
        return nil
    }

    private static let filenameDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter
    }()

    /// Читаемое имя файла с датой и временем: например "Screenshot 2026-12-30 20.01.48.png"
    nonisolated public static func formattedFilename(
        prefix: String = "Screenshot",
        format: AppSettings.ExportImageFormat = .png,
        date: Date = Date()
    ) -> String {
        let timestamp = filenameDateFormatter.string(from: date)
        return "\(prefix) \(timestamp).\(format.fileExtension)"
    }

    /// Сохранение изображения через нативный NSSavePanel. Возвращает true, если файл успешно записан
    @MainActor
    @discardableResult
    public static func saveImageWithDialog(
        _ image: NSImage,
        defaultName: String = "Screenshot",
        format: AppSettings.ExportImageFormat? = nil
    ) -> Bool {
        let fmt = format ?? AppSettings.shared.defaultExportFormat
        let panel = NSSavePanel()
        panel.allowedContentTypes = [fmt.utType]
        panel.canCreateDirectories = true
        panel.directoryURL = defaultSaveDirectoryURL()
        panel.nameFieldStringValue = formattedFilename(prefix: defaultName, format: fmt)

        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else {
            return false
        }
        let chosenFormat = AppSettings.ExportImageFormat.from(fileExtension: url.pathExtension) ?? fmt
        guard saveImage(image, to: url, format: chosenFormat) else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("editor.save_error")
            alert.informativeText = url.lastPathComponent
            alert.addButton(withTitle: L("alert.ok"))
            alert.runModal()
            return false
        }
        return true
    }

    /// Извлечение максимального по разрешению CGImage из NSImage
    @MainActor
    public static func cgImage(from image: NSImage) -> CGImage? {
        var bestCG: CGImage?
        var bestPixels = 0
        for rep in image.representations {
            if let bitmapRep = rep as? NSBitmapImageRep, let cg = bitmapRep.cgImage {
                let area = cg.width * cg.height
                if area > bestPixels {
                    bestPixels = area
                    bestCG = cg
                }
            }
        }
        if let bestCG {
            return bestCG
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    /// Даунскейл Retina-изображения (2×) до логического размера в поинтах (1×)
    @MainActor
    public static func downscaledTo1x(_ image: NSImage) -> NSImage {
        guard let cg = cgImage(from: image) else { return image }
        let targetW = max(1, Int(round(image.size.width)))
        let targetH = max(1, Int(round(image.size.height)))
        guard cg.width > targetW || cg.height > targetH else { return image }

        let fallbackSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let preferredSpace = cg.colorSpace ?? fallbackSpace
        let ctx = CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: preferredSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) ?? CGContext(
            data: nil,
            width: targetW,
            height: targetH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: fallbackSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        guard let ctx else {
            return image
        }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: targetW, height: targetH))
        guard let scaledCG = ctx.makeImage() else { return image }
        return NSImage(cgImage: scaledCG, size: NSSize(width: targetW, height: targetH))
    }

    /// PNG-данные изображения (напрямую через ImageIO / CGImageDestination)
    @MainActor
    public static func pngData(from image: NSImage) -> Data? {
        guard let cgImage = cgImage(from: image) else {
            return nil
        }
        return pngData(from: cgImage)
    }

    /// Потокобезопасное кодирование CGImage в PNG (можно вызывать вне MainActor)
    nonisolated public static func pngData(from cgImage: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    /// Потокобезопасное кодирование CGImage в PNG, JPEG или WebP
    nonisolated public static func encode(
        _ cgImage: CGImage,
        format: AppSettings.ExportImageFormat,
        quality: Double = 0.9
    ) -> Data? {
        switch format {
        case .png:
            return pngData(from: cgImage)
        case .jpeg:
            return jpegData(from: cgImage, quality: quality)
        case .webp:
            return webpData(from: cgImage, quality: quality)
        }
    }

    /// Кодирование NSImage в PNG, JPEG или WebP
    @MainActor
    public static func encode(
        _ image: NSImage,
        format: AppSettings.ExportImageFormat,
        quality: Double = 0.9
    ) -> Data? {
        guard let cgImage = cgImage(from: image) else {
            return nil
        }
        return encode(cgImage, format: format, quality: quality)
    }

    nonisolated private static func jpegData(from cgImage: CGImage, quality: Double) -> Data? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            return nil
        }
        // Белая подложка, чтобы прозрачные углы и тени не становились чёрными в JPEG
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let opaqueImage = ctx.makeImage() else { return nil }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            data as CFMutableData,
            "public.jpeg" as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let clampedQuality = max(0.1, min(1.0, quality))
        let options = [kCGImageDestinationLossyCompressionQuality: clampedQuality] as CFDictionary
        CGImageDestinationAddImage(destination, opaqueImage, options)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    nonisolated private static func webpData(from cgImage: CGImage, quality: Double) -> Data? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let rgbaImage = ctx.makeImage() else { return nil }
        let config = WebpEncoderConfig.preset(.picture, quality: Float(max(1, min(100, quality * 100))))
        do {
            return try WebPEncoder().encode(RGBA: rgbaImage, config: config)
        } catch {
            AppLogger.export.error("Failed to encode WebP: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Атомарная запись NSImage в файл по URL (формат определяется параметром или расширением файла)
    @MainActor
    @discardableResult
    public static func saveImage(
        _ image: NSImage,
        to url: URL,
        format: AppSettings.ExportImageFormat? = nil,
        quality: Double = 0.9
    ) -> Bool {
        let resolvedFormat = format ?? AppSettings.ExportImageFormat.from(fileExtension: url.pathExtension) ?? .png
        guard let data = encode(image, format: resolvedFormat, quality: quality) else {
            AppLogger.export.error("Failed to encode \(resolvedFormat.displayName, privacy: .public) for \(url.path, privacy: .public)")
            return false
        }
        do {
            try data.write(to: url, options: .atomic)
            return true
        } catch {
            AppLogger.export.error("Failed to save \(resolvedFormat.displayName, privacy: .public) to \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Копирование NSImage в буфер обмена в формате PNG
    @MainActor
    public static func copyToClipboard(_ image: NSImage) {
        if let png = pngData(from: image) {
            copyToClipboard(pngData: png)
        } else {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.writeObjects([image])
        }
    }

    /// Копирование уже готовых PNG-данных в буфер обмена без повторного кодирования
    @MainActor
    public static func copyToClipboard(pngData: Data) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        pasteboard.writeObjects([item])
    }

    /// Копирование текста в буфер обмена
    @MainActor
    public static func copyText(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    nonisolated static func sanitizedDragFilename(_ raw: String) -> String {
        let base = (raw as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "\\", with: "")
            .replacingOccurrences(of: ":", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty || base == "." || base == ".." {
            return "Screenshot"
        }
        return base
    }

    /// Асинхронный NSItemProvider для Drag & Drop без блокировки главного потока
    @MainActor
    public static func makeDragItemProvider(for image: NSImage, filename: String = "Screenshot") -> NSItemProvider {
        guard let cgImage = cgImage(from: image) else {
            return NSItemProvider(object: image)
        }
        let safeName = sanitizedDragFilename(filename)
        scheduleDragTempCleanupIfNeeded()
        let provider = NSItemProvider()
        provider.suggestedName = safeName
        provider.registerFileRepresentation(
            forTypeIdentifier: UTType.png.identifier,
            fileOptions: [],
            visibility: .all
        ) { completion in
            Task.detached(priority: .userInitiated) {
                guard let png = Self.pngData(from: cgImage) else {
                    completion(nil, false, CocoaError(.fileWriteUnknown))
                    return
                }
                let tempDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("JustScreenshotDrag", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    let fileURL = tempDir.appendingPathComponent("\(safeName)-\(UUID().uuidString.prefix(8)).png")
                    try png.write(to: fileURL, options: .atomic)
                    completion(fileURL, false, nil)
                } catch {
                    completion(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }

    @MainActor
    private static func scheduleDragTempCleanupIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastDragCleanupDate) >= 600 else { return }
        lastDragCleanupDate = now
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("JustScreenshotDrag", isDirectory: true)
        Task.detached(priority: .utility) {
            let fileManager = FileManager.default
            if let urls = try? fileManager.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: [.creationDateKey]) {
                let hourAgo = Date().addingTimeInterval(-3600)
                for url in urls {
                    if let values = try? url.resourceValues(forKeys: [.creationDateKey]),
                       let date = values.creationDate, date < hourAgo {
                        try? fileManager.removeItem(at: url)
                    }
                }
            }
        }
    }
}
