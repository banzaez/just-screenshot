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
    public var isFavorite: Bool
    public var ocrText: String?
    let pointSize: CGSize?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        width: Int,
        height: Int,
        kind: HistoryMediaKind = .image,
        duration: Double? = nil,
        externalFilePath: String? = nil,
        pointSize: CGSize? = nil,
        isFavorite: Bool = false,
        ocrText: String? = nil
    ) {
        self.id = id
        self.date = date
        self.width = width
        self.height = height
        self.kind = kind
        self.duration = duration
        self.externalFilePath = externalFilePath
        self.pointSize = pointSize
        self.isFavorite = isFavorite
        self.ocrText = ocrText
    }

    private enum CodingKeys: String, CodingKey {
        case id, date, width, height, kind, duration, externalFilePath, pointSize, isFavorite, ocrText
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
        self.isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        self.ocrText = try container.decodeIfPresent(String.self, forKey: .ocrText)
    }
}

/// Хранилище истории: PNG-снимки, ссылки на MP4-видеозаписи + index.json
@Observable
@MainActor
public final class HistoryStore {
    public static let shared = HistoryStore()

    public internal(set) var entries: [HistoryEntry] = []

    struct PendingImageWrite {
        let token: UUID
        let previous: HistoryEntry?
        let pointSize: CGSize
        let cgImage: CGImage
        let preencodedPNG: Data?
        let url: URL
        let sourcePointSize: CGSize?
        let sourceCGImage: CGImage?
        let sourceURL: URL?
        let editorState: AnnotationEditorState?
        let editsURL: URL?
        let task: Task<Void, Never>
    }

    @ObservationIgnored let directory: URL
    @ObservationIgnored let indexURL: URL
    @ObservationIgnored let maxEntries: Int
    @ObservationIgnored let ocrIndexingEnabled: Bool
    @ObservationIgnored let thumbnails = NSCache<NSUUID, NSImage>()
    @ObservationIgnored var pendingImageWrites: [UUID: PendingImageWrite] = [:]
    @ObservationIgnored var inFlightThumbnails: [UUID: Task<NSImage?, Never>] = [:]
    @ObservationIgnored var ocrTasks: [UUID: Task<Void, Never>] = [:]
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

    struct PendingDelete {
        let entry: HistoryEntry
        let index: Int
        let files: [FileSnapshot]
        let task: Task<Void, Never>
    }
    @ObservationIgnored var pendingDeletes: [UUID: PendingDelete] = [:]
    @ObservationIgnored var saveIndexTask: Task<Void, Never>?
    @ObservationIgnored let imageWriteQueue = DispatchQueue(label: "com.justscreenshot.history.images")
    @ObservationIgnored let indexWriteQueue = DispatchQueue(label: "com.justscreenshot.history.index")
    @ObservationIgnored nonisolated(unsafe) private var terminateObserver: NSObjectProtocol?

    internal init(
        directory: URL? = nil,
        observeTermination: Bool = true,
        maxEntries: Int = 300,
        enableOCRIndexing: Bool? = nil
    ) {
        self.maxEntries = max(1, maxEntries)
        self.ocrIndexingEnabled = enableOCRIndexing ?? (directory == nil)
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

    public func sourceImageURL(for entry: HistoryEntry) -> URL {
        AnnotationEditorStateStore.companionSourceURL(for: fileURL(for: entry))
    }

    public func editorStateURL(for entry: HistoryEntry) -> URL {
        AnnotationEditorStateStore.companionEditsURL(for: fileURL(for: entry))
    }

    func companionImageURLs(forImageURL url: URL) -> [URL] {
        [
            AnnotationEditorStateStore.companionSourceURL(for: url),
            AnnotationEditorStateStore.companionEditsURL(for: url)
        ]
    }


    /// Проверяет, существует ли запись с заданным id в истории
    public func contains(id: UUID) -> Bool {
        entries.contains(where: { $0.id == id })
    }

    /// Ожидание завершения фоновой записи конкретного снимка (для тестов и немедленного drag/export)

    /// Возвращает URL файла если он уже на диске, иначе nil
    public func existingFileURL(for entry: HistoryEntry) -> URL? {
        let url = fileURL(for: entry)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Мгновенное получение уже закэшированной в памяти миниатюры без I/O и задержек
}
