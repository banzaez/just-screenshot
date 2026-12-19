import Testing
import Foundation
import AppKit
@testable import JustScreenshotApp

@Suite("Isolated HistoryStore Tests")
struct IsolatedHistoryStoreTests {

    @Test func testHistoryEntryBackwardCompatibilityAndVideoSupport() throws {
        let legacyID = UUID()
        let legacyJSON = """
        {"id":"\(legacyID.uuidString)","date":1000000,"width":1920,"height":1080}
        """.data(using: .utf8)!

        let decodedLegacy = try JSONDecoder().decode(HistoryEntry.self, from: legacyJSON)
        #expect(decodedLegacy.id == legacyID)
        #expect(decodedLegacy.kind == .image)
        #expect(decodedLegacy.duration == nil)
        #expect(decodedLegacy.externalFilePath == nil)

        let videoEntry = HistoryEntry(
            width: 1280,
            height: 720,
            kind: .video,
            duration: 14.5,
            externalFilePath: "/tmp/test_recording.mp4"
        )
        let encoded = try JSONEncoder().encode(videoEntry)
        let decodedVideo = try JSONDecoder().decode(HistoryEntry.self, from: encoded)
        #expect(decodedVideo.kind == .video)
        #expect(decodedVideo.duration == 14.5)
        #expect(decodedVideo.externalFilePath == "/tmp/test_recording.mp4")
    }

    @Test @MainActor func testHistoryStorePendingWriteAndThumbnailsIsolated() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        let largeImage = makeSolidNSImage(size: NSSize(width: 1200, height: 800), color: .blue)
        let testID = UUID()

        let entry = try #require(store.add(largeImage, id: testID))
        let cached = try #require(store.cachedThumbnail(for: entry))
        #expect(cached.size.width <= 560)
        #expect(cached.size.height <= 560)

        await store.waitForPendingWrite(id: testID)
        let savedURL = try #require(store.existingFileURL(for: entry))
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
    }

    @Test @MainActor func testHistoryStoreFlushPendingWritesPersistsSynchronously() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryFlush-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        let img = makeSolidNSImage(size: NSSize(width: 240, height: 180), color: .green)
        let id = UUID()

        let entry = try #require(store.add(img, id: id))
        // Сразу сбрасываем на диск, не дожидаясь фоновой задачи
        store.flushPendingWrites()

        let savedURL = try #require(store.existingFileURL(for: entry))
        #expect(FileManager.default.fileExists(atPath: savedURL.path))
        #expect(FileManager.default.fileExists(atPath: tempDir.appendingPathComponent("index.json").path))

        // Перезагрузка из index.json должна увидеть сохранённую запись
        let reloaded = HistoryStore(directory: tempDir, observeTermination: false)
        #expect(reloaded.entries.contains(where: { $0.id == id }))
    }

    @Test @MainActor func testHistoryStoreRepeatedAddSameIDNoRace() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistorySameID-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        let sharedID = UUID()
        let first = makeSolidNSImage(size: NSSize(width: 40, height: 40), color: .red)
        let second = makeSolidNSImage(size: NSSize(width: 40, height: 40), color: .blue)

        _ = store.add(first, id: sharedID)
        let secondEntry = try #require(store.add(second, id: sharedID))

        await store.waitForPendingWrite(id: sharedID)
        let savedURL = try #require(store.existingFileURL(for: secondEntry))
        let diskImage = try #require(NSImage(contentsOf: savedURL))
        let cg = try #require(ImageExporter.cgImage(from: diskImage))
        let sampler = ScreenPixelSampler(image: cg)
        let hex = sampler.getPixelHex(at: CGPoint(x: 20, y: 20), viewBounds: CGRect(x: 0, y: 0, width: 40, height: 40))
        #expect(hex == "#0000FF")
    }

    @Test @MainActor func testHistoryStoreClearPreservesExternalVideos() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryVideoClear-\(UUID().uuidString)", isDirectory: true)
        let externalVideoDir = FileManager.default.temporaryDirectory.appendingPathComponent("ExternalVideo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: externalVideoDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: tempDir)
            try? FileManager.default.removeItem(at: externalVideoDir)
        }

        let videoURL = externalVideoDir.appendingPathComponent("recording.mp4")
        let trackURL = CursorTrackRecorder.companionTrackURL(for: videoURL)
        try Data([0x00, 0x01, 0x02]).write(to: videoURL)
        try Data("{}".utf8).write(to: trackURL)

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        _ = store.addVideo(url: videoURL, width: 1280, height: 720, duration: 5.0)
        #expect(store.entries.count == 1)

        store.clear()
        #expect(store.entries.isEmpty)
        #expect(FileManager.default.fileExists(atPath: videoURL.path))
        #expect(FileManager.default.fileExists(atPath: trackURL.path))
    }

    @Test @MainActor func testHistoryStoreBacksUpCorruptIndex() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryCorrupt-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let indexURL = tempDir.appendingPathComponent("index.json")
        let corruptPayload = Data("{not valid json".utf8)
        try corruptPayload.write(to: indexURL)

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        #expect(store.entries.isEmpty)

        let backupURL = indexURL.appendingPathExtension("corrupt")
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        #expect(try Data(contentsOf: backupURL) == corruptPayload)
        #expect(!FileManager.default.fileExists(atPath: indexURL.path))
    }

    @Test @MainActor func testHistoryStoreScheduleDeleteAndUndo() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryUndo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        let first = try #require(store.add(makeSolidNSImage(size: NSSize(width: 20, height: 20), color: .red)))
        let second = try #require(store.add(makeSolidNSImage(size: NSSize(width: 30, height: 30), color: .blue)))
        #expect(store.entries.count == 2)
        #expect(store.contains(id: first.id))

        store.scheduleDelete(first, undoWindowSeconds: 10.0)
        #expect(store.entries.count == 1)
        #expect(!store.contains(id: first.id))
        #expect(store.entries.first?.id == second.id)

        store.undoDelete(id: first.id)
        #expect(store.entries.count == 2)
        #expect(store.contains(id: first.id))
        #expect(store.entries[1].id == first.id)
    }

    @Test @MainActor func testHistoryStoreUpdateImageReplacesWithoutDuplicate() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryUpdate-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = HistoryStore(directory: tempDir, observeTermination: false)
        let id = UUID()
        _ = try #require(store.add(makeSolidNSImage(size: NSSize(width: 40, height: 30), color: .red), id: id))
        #expect(store.entries.count == 1)
        #expect(store.entries[0].width == 40)

        let updated = try #require(store.updateImage(makeSolidNSImage(size: NSSize(width: 80, height: 60), color: .green), for: id))
        await store.waitForPendingWrite(id: id)
        #expect(store.entries.count == 1)
        #expect(updated.id == id)
        #expect(store.entries[0].width == 80)
        #expect(store.entries[0].height == 60)
    }
}
