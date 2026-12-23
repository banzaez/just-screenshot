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

extension IsolatedHistoryStoreTests {
    @Test @MainActor func replacementSupersedesPendingDeletion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)
        let url = dir.appendingPathComponent("test.mp4")
        try Data([1]).write(to: url)
        let snapshot = try #require(HistoryStore.FileSnapshot(url))
        #expect(snapshot.isCurrent)
        let original = store.addVideo(url: url, width: 1, height: 1, duration: 1)
        store.scheduleDelete(original)
        try Data([2]).write(to: url, options: .atomic)
        #expect(!snapshot.isCurrent)
        let replacement = store.addVideo(url: url, width: 2, height: 2, duration: 2)
        store.undoDelete(id: original.id)
        #expect(store.entries == [replacement])
    }

    @Test @MainActor func clearInvalidatesUndoAndKeepsVideo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)
        let url = dir.appendingPathComponent("movie.mp4")
        try Data([1]).write(to: url)
        let video = store.addVideo(url: url, width: 1, height: 1, duration: 1)
        store.scheduleDelete(video)
        store.clear()
        store.undoDelete(id: video.id)
        #expect(store.entries.isEmpty)
        #expect(try Data(contentsOf: url) == Data([1]))
    }

    @Test @MainActor func retinaHistoryPreservesPointSizeAndPixelDimensions() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)
        let size = CGSize(width: 80, height: 50)
        let entry = try #require(store.add(makeSolidNSImage(size: size, color: .blue, scale: 2)))
        await store.waitForPendingWrite(id: entry.id)
        store.flushPendingWrites()
        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        let saved = try #require(reloaded.entries.first)
        #expect(saved.width == 160 && saved.height == 100)
        #expect(reloaded.image(for: saved)?.size == size)
        #expect(await reloaded.imageAsync(for: saved)?.size == size)
    }

    @Test @MainActor func failedWriteRemovesMissingPNG() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: dir)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)
        let entry = try #require(store.add(makeSolidNSImage(size: CGSize(width: 8, height: 8), color: .blue)))
        await store.waitForPendingWrite(id: entry.id)
        #expect(store.entries.isEmpty)
        #expect(store.cachedThumbnail(for: entry) == nil)
    }
}

extension IsolatedHistoryStoreTests {
    @Test @MainActor func unavailableVideoDirectorySurvivesReloadAndPruning() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)
        let url = dir.appendingPathComponent("offline/movie.mp4")
        let entry = store.addVideo(url: url, width: 1, height: 1, duration: 1)
        store.flushPendingWrites()
        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        reloaded.pruneMissingFiles()
        #expect(reloaded.contains(id: entry.id))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        reloaded.pruneMissingFiles()
        #expect(reloaded.entries.isEmpty)
    }
}
