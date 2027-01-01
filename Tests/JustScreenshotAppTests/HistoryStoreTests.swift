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

    @Test @MainActor func nonDestructiveEditorSourceRoundTripAndNoDuplicateBackdrop() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistorySidecar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)

        let id = UUID()
        let baseSize = CGSize(width: 120, height: 80)
        let baseImage = makeSolidNSImage(size: baseSize, color: .white, scale: 2.0)
        let model = AnnotationEditorModel(capturedItem: CapturedItem(id: id, image: baseImage, rect: .zero))
        model.showBackdrop = true
        model.backdropPreset = .ocean
        model.backdropPadding = 24
        model.backdropCornerRadius = 16
        model.backdropShadowRadius = 18
        model.addShadow = true
        model.showWindowFrame = true
        model.appendItem(AnnotationItem(tool: .arrow, startPoint: CGPoint(x: 10, y: 10), endPoint: CGPoint(x: 60, y: 40), color: .green, lineWidth: 5))
        model.appendItem(AnnotationItem(tool: .counter, startPoint: CGPoint(x: 30, y: 30), endPoint: CGPoint(x: 30, y: 30), counterNumber: 3, fontSize: 18))

        let firstRender = model.renderFinalImage()
        let expectedSize = CGSize(width: baseSize.width + 48, height: baseSize.height + WindowTitlebarSpec.height + 48)
        #expect(abs(firstRender.size.width - expectedSize.width) < 0.5)
        #expect(abs(firstRender.size.height - expectedSize.height) < 0.5)

        let exportedState = model.exportEditorState()
        let entry = try #require(store.updateImage(firstRender, for: id, sourceImage: model.currentBaseImage, editorState: exportedState))
        await store.waitForPendingWrite(id: id)
        store.flushPendingWrites()

        // Проверяем, что sidecar-файлы созданы
        #expect(FileManager.default.fileExists(atPath: store.sourceImageURL(for: entry).path))
        #expect(FileManager.default.fileExists(atPath: store.editorStateURL(for: entry).path))

        // Перезагрузка хранилища и повторное открытие редактора
        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        let restored = try #require(reloaded.loadEditorSource(forID: id))
        #expect(abs(restored.image.size.width - baseSize.width) < 0.5)
        #expect(abs(restored.image.size.height - baseSize.height) < 0.5)
        #expect(restored.state == exportedState)

        let reopenedModel = AnnotationEditorModel(
            capturedItem: CapturedItem(id: id, image: restored.image, rect: .zero),
            restoredState: restored.state
        )
        #expect(reopenedModel.items.count == 2)
        #expect(reopenedModel.nextCounterNumber == 4)
        #expect(reopenedModel.backdropPreset == .ocean)
        #expect(reopenedModel.showWindowFrame == true)

        let secondRender = reopenedModel.renderFinalImage()
        #expect(abs(secondRender.size.width - firstRender.size.width) < 0.5)
        #expect(abs(secondRender.size.height - firstRender.size.height) < 0.5)
    }

    @Test @MainActor func rapidDoubleUpdateStillPersistsSidecarsAndPreservesOriginalSource() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryDoubleSave-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)

        let id = UUID()
        let src1 = makeSolidNSImage(size: CGSize(width: 100, height: 80), color: .red)
        let state1 = AnnotationEditorState(
            items: [],
            nextCounterNumber: 1,
            showBackdrop: true,
            backdropPresetKey: BackdropPreset.aurora.storageKey,
            backdropPadding: 20,
            backdropCornerRadius: 12,
            backdropShadowRadius: 24,
            addShadow: true,
            showWindowFrame: false,
            sourcePointSize: src1.size
        )
        let state2 = AnnotationEditorState(
            items: [],
            nextCounterNumber: 2,
            showBackdrop: false,
            backdropPresetKey: BackdropPreset.graphite.storageKey,
            backdropPadding: 10,
            backdropCornerRadius: 8,
            backdropShadowRadius: 12,
            addShadow: false,
            showWindowFrame: true,
            sourcePointSize: src1.size
        )

        _ = store.updateImage(src1, for: id, sourceImage: src1, editorState: state1)
        _ = store.updateImage(src1, for: id, sourceImage: src1, editorState: state2)
        await store.waitForPendingWrite(id: id)

        let entry = try #require(store.entries.first(where: { $0.id == id }))
        #expect(FileManager.default.fileExists(atPath: store.sourceImageURL(for: entry).path))
        #expect(FileManager.default.fileExists(atPath: store.editorStateURL(for: entry).path))
        let loaded = try #require(store.loadEditorSource(forID: id))
        #expect(loaded.state == state2)

        // Последующее сохранение не перезаписывает уже сохранённый оригинал .source.png
        let cropped = makeSolidNSImage(size: CGSize(width: 50, height: 40), color: .green)
        _ = store.updateImage(cropped, for: id, sourceImage: cropped, editorState: state2)
        await store.waitForPendingWrite(id: id)

        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        let afterUpdate = try #require(reloaded.loadEditorSource(forID: id))
        #expect(abs(afterUpdate.image.size.width - 100) < 0.5)
        #expect(abs(afterUpdate.image.size.height - 80) < 0.5)
    }

    @Test @MainActor func pruneMissingFilesCleansOrphanedSidecars() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryPruneSidecar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)

        let id = UUID()
        let img = makeSolidNSImage(size: CGSize(width: 40, height: 40), color: .blue)
        let state = AnnotationEditorState(
            items: [],
            nextCounterNumber: 1,
            showBackdrop: true,
            backdropPresetKey: BackdropPreset.aurora.storageKey,
            backdropPadding: 16,
            backdropCornerRadius: 10,
            backdropShadowRadius: 12,
            addShadow: true,
            showWindowFrame: false,
            sourcePointSize: img.size
        )
        let entry = try #require(store.updateImage(img, for: id, sourceImage: img, editorState: state))
        await store.waitForPendingWrite(id: id)

        let pngURL = store.fileURL(for: entry)
        let srcURL = store.sourceImageURL(for: entry)
        let editsURL = store.editorStateURL(for: entry)
        try FileManager.default.removeItem(at: pngURL)

        store.pruneMissingFiles()
        #expect(store.entries.isEmpty)
        for _ in 0..<20 {
            if !FileManager.default.fileExists(atPath: srcURL.path)
                && !FileManager.default.fileExists(atPath: editsURL.path) {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(!FileManager.default.fileExists(atPath: srcURL.path))
        #expect(!FileManager.default.fileExists(atPath: editsURL.path))
    }

    @Test @MainActor func clearRemovesSidecarFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryClearSidecar-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)

        let id = UUID()
        let img = makeSolidNSImage(size: CGSize(width: 40, height: 40), color: .blue)
        let state = AnnotationEditorState(
            items: [],
            nextCounterNumber: 1,
            showBackdrop: true,
            backdropPresetKey: BackdropPreset.aurora.storageKey,
            backdropPadding: 16,
            backdropCornerRadius: 10,
            backdropShadowRadius: 12,
            addShadow: true,
            showWindowFrame: false,
            sourcePointSize: img.size
        )
        let entry = try #require(store.updateImage(img, for: id, sourceImage: img, editorState: state))
        await store.waitForPendingWrite(id: id)

        let pngURL = store.fileURL(for: entry)
        let srcURL = store.sourceImageURL(for: entry)
        let editsURL = store.editorStateURL(for: entry)
        #expect(FileManager.default.fileExists(atPath: pngURL.path))
        #expect(FileManager.default.fileExists(atPath: srcURL.path))
        #expect(FileManager.default.fileExists(atPath: editsURL.path))

        store.clear()
        // Даём фоновой задаче удаления завершиться
        for _ in 0..<20 {
            if !FileManager.default.fileExists(atPath: pngURL.path)
                && !FileManager.default.fileExists(atPath: srcURL.path)
                && !FileManager.default.fileExists(atPath: editsURL.path) {
                break
            }
            try await Task.sleep(nanoseconds: 25_000_000)
        }
        #expect(!FileManager.default.fileExists(atPath: pngURL.path))
        #expect(!FileManager.default.fileExists(atPath: srcURL.path))
        #expect(!FileManager.default.fileExists(atPath: editsURL.path))
    }

    @Test @MainActor func nonDestructiveCropPreservesOriginalSourceAndCanReset() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryCropRestore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)

        let id = UUID()
        let originalSize = CGSize(width: 200, height: 100)
        let original = makeSolidNSImage(size: originalSize, color: .white, scale: 2.0)
        let model = AnnotationEditorModel(capturedItem: CapturedItem(id: id, image: original, rect: .zero))
        model.showBackdrop = false
        model.showWindowFrame = false
        model.appendItem(AnnotationItem(tool: .arrow, startPoint: CGPoint(x: 60, y: 30), endPoint: CGPoint(x: 120, y: 70)))

        model.cropRect = CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        model.applyCrop()
        #expect(model.isCropped)
        #expect(abs(model.currentBaseImage.size.width - 100) < 0.5)
        #expect(abs(model.currentBaseImage.size.height - 60) < 0.5)
        #expect(abs(model.items[0].startPoint.x - 10) < 0.5)
        #expect(abs(model.items[0].startPoint.y - 10) < 0.5)

        let rendered = model.renderFinalImage()
        _ = store.updateImage(rendered, for: id, sourceImage: model.capturedItem.image, editorState: model.exportEditorState())
        await store.waitForPendingWrite(id: id)
        store.flushPendingWrites()

        // Перезагрузка хранилища: .source.png должен оставаться оригинальным (200x100)
        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        let restored = try #require(reloaded.loadEditorSource(forID: id))
        #expect(abs(restored.image.size.width - originalSize.width) < 0.5)
        #expect(abs(restored.image.size.height - originalSize.height) < 0.5)
        #expect(restored.state.appliedCropRect != nil)

        let reopened = AnnotationEditorModel(
            capturedItem: CapturedItem(id: id, image: restored.image, rect: .zero),
            restoredState: restored.state
        )
        #expect(reopened.isCropped)
        #expect(abs(reopened.currentBaseImage.size.width - 100) < 0.5)
        #expect(abs(reopened.currentBaseImage.size.height - 60) < 0.5)
        #expect(abs(reopened.items[0].startPoint.x - 10) < 0.5)
        #expect(abs(reopened.items[0].startPoint.y - 10) < 0.5)

        // Сброс кропа возвращает оригинальный кадр и координаты аннотации
        reopened.resetCrop()
        #expect(!reopened.isCropped)
        #expect(abs(reopened.currentBaseImage.size.width - originalSize.width) < 0.5)
        #expect(abs(reopened.currentBaseImage.size.height - originalSize.height) < 0.5)
        #expect(abs(reopened.items[0].startPoint.x - 60) < 0.5)
        #expect(abs(reopened.items[0].startPoint.y - 30) < 0.5)
        #expect(abs(reopened.items[0].endPoint.x - 120) < 0.5)
        #expect(abs(reopened.items[0].endPoint.y - 70) < 0.5)
    }

    @Test @MainActor func persistedUndoRedoHistoryWorksAcrossReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryUndoPersist-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = HistoryStore(directory: dir, observeTermination: false)

        let id = UUID()
        let originalSize = CGSize(width: 200, height: 100)
        let original = makeSolidNSImage(size: originalSize, color: .white, scale: 2.0)
        let model = AnnotationEditorModel(capturedItem: CapturedItem(id: id, image: original, rect: .zero))
        model.showBackdrop = false
        model.showWindowFrame = false

        // Шаг 1: стрелка
        model.appendItem(AnnotationItem(tool: .arrow, startPoint: CGPoint(x: 60, y: 30), endPoint: CGPoint(x: 120, y: 70)))
        // Шаг 2: кроп (0.25, 0.2, 0.5, 0.6) -> offset (50, 20), size (100, 60)
        model.cropRect = CGRect(x: 0.25, y: 0.2, width: 0.5, height: 0.6)
        model.applyCrop()
        // Шаг 3: счётчик
        model.appendItem(AnnotationItem(tool: .counter, startPoint: CGPoint(x: 20, y: 20), endPoint: CGPoint(x: 20, y: 20), counterNumber: model.nextCounterNumber))
        // Откат шага 3 -> есть и Undo, и Redo
        model.undo()
        #expect(model.canUndo)
        #expect(model.canRedo)
        #expect(model.items.count == 1)

        let rendered = model.renderFinalImage()
        _ = store.updateImage(rendered, for: id, sourceImage: model.capturedItem.image, editorState: model.exportEditorState())
        await store.waitForPendingWrite(id: id)
        store.flushPendingWrites()

        // Перезагружаем хранилище и открываем заново
        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        let restored = try #require(reloaded.loadEditorSource(forID: id))
        let reopened = AnnotationEditorModel(
            capturedItem: CapturedItem(id: id, image: restored.image, rect: .zero),
            restoredState: restored.state
        )

        #expect(reopened.canUndo)
        #expect(reopened.canRedo)
        #expect(reopened.isCropped)
        #expect(reopened.items.count == 1)

        // Redo возвращает счётчик
        reopened.redo()
        #expect(reopened.items.count == 2)
        #expect(!reopened.canRedo)

        // Undo убирает счётчик (кроп остаётся)
        reopened.undo()
        #expect(reopened.items.count == 1)
        #expect(reopened.isCropped)
        #expect(abs(reopened.currentBaseImage.size.width - 100) < 0.5)

        // Undo откатывает кроп к оригиналу 200×100 и возвращает координаты стрелки
        reopened.undo()
        #expect(!reopened.isCropped)
        #expect(abs(reopened.currentBaseImage.size.width - originalSize.width) < 0.5)
        #expect(abs(reopened.currentBaseImage.size.height - originalSize.height) < 0.5)
        #expect(abs(reopened.items[0].startPoint.x - 60) < 0.5)
        #expect(abs(reopened.items[0].startPoint.y - 30) < 0.5)

        // Undo удаляет стрелку -> стек пуст
        reopened.undo()
        #expect(reopened.items.isEmpty)
        #expect(!reopened.canUndo)
    }

    @Test @MainActor func favoritesPersistAndArePreservedOnUpdate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryFav-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = HistoryStore(directory: dir, observeTermination: false)
        let id = UUID()
        let img = makeSolidNSImage(size: NSSize(width: 64, height: 48), color: .systemBlue)
        let entry = try #require(store.add(img, id: id))
        #expect(!entry.isFavorite)

        store.toggleFavorite(id: id)
        #expect(store.entries.first(where: { $0.id == id })?.isFavorite == true)

        let updatedImg = makeSolidNSImage(size: NSSize(width: 64, height: 48), color: .systemGreen)
        store.updateImage(updatedImg, for: id)
        #expect(store.entries.first(where: { $0.id == id })?.isFavorite == true)

        store.flushPendingWrites()

        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        #expect(reloaded.entries.first(where: { $0.id == id })?.isFavorite == true)
    }

    @Test @MainActor func favoritesAreProtectedFromEviction() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryEvict-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = HistoryStore(directory: dir, observeTermination: false, maxEntries: 2)
        let favID = UUID()
        let secondID = UUID()
        let thirdID = UUID()

        _ = store.add(makeSolidNSImage(size: NSSize(width: 32, height: 32), color: .red), id: favID)
        store.toggleFavorite(id: favID)
        _ = store.add(makeSolidNSImage(size: NSSize(width: 32, height: 32), color: .green), id: secondID)
        _ = store.add(makeSolidNSImage(size: NSSize(width: 32, height: 32), color: .blue), id: thirdID)

        #expect(store.entries.count == 2)
        #expect(store.contains(id: favID))
        #expect(store.contains(id: thirdID))
        #expect(!store.contains(id: secondID))
    }

    @Test @MainActor func ocrTextPersistsAndStorageBytesAreCalculated() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryOCR-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = HistoryStore(directory: dir, observeTermination: false)
        let id = UUID()
        _ = store.add(makeSolidNSImage(size: NSSize(width: 80, height: 60), color: .white), id: id)
        store.setOCRText("Invoice 2026-1234", for: id)
        await store.waitForPendingWrite(id: id)

        let totalBytes = await store.calculateTotalStorageBytes()
        #expect(totalBytes > 0)

        store.flushPendingWrites()
        let reloaded = HistoryStore(directory: dir, observeTermination: false)
        #expect(reloaded.entries.first(where: { $0.id == id })?.ocrText == "Invoice 2026-1234")
    }

    @Test @MainActor func retentionPolicyEvictsOldAndOversizedWhileProtectingFavorites() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryRetention-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = HistoryStore(directory: dir, observeTermination: false)
        let img = makeSolidNSImage(size: NSSize(width: 64, height: 64), color: .systemBlue)

        let favID = UUID()
        let oldID = UUID()
        let recentID = UUID()
        let newestID = UUID()

        _ = store.add(img, id: oldID)
        _ = store.add(img, id: favID)
        _ = store.add(img, id: recentID)
        _ = store.add(img, id: newestID)

        store.toggleFavorite(id: favID)
        await store.waitForPendingWrite(id: oldID)
        await store.waitForPendingWrite(id: favID)
        await store.waitForPendingWrite(id: recentID)
        await store.waitForPendingWrite(id: newestID)

        let futureNow = Date().addingTimeInterval(40 * 86_400)
        // Все записи старше 30 дней: удаляются все не-избранные, избранная остаётся
        await store.enforceRetentionPolicy(maxAgeDays: 30, maxStorageBytes: 0, now: futureNow)
        #expect(store.entries.count == 1)
        #expect(store.contains(id: favID))

        // Проверка лимита по размеру (1 байт): удаляется не-избранная, избранная остаётся
        let extraID = UUID()
        _ = store.add(img, id: extraID)
        await store.waitForPendingWrite(id: extraID)
        await store.enforceRetentionPolicy(maxAgeDays: 0, maxStorageBytes: 1)
        #expect(store.contains(id: favID))
        #expect(!store.contains(id: extraID))
    }

    @Test @MainActor func retentionStorageQuotaIgnoresExternalVideos() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryExternalQuota-\(UUID().uuidString)", isDirectory: true)
        let extDir = FileManager.default.temporaryDirectory.appendingPathComponent("ExternalVideos-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: dir)
            try? FileManager.default.removeItem(at: extDir)
        }

        let store = HistoryStore(directory: dir, observeTermination: false)
        let img = makeSolidNSImage(size: NSSize(width: 32, height: 32), color: .systemGreen)
        let shotID = UUID()
        _ = store.add(img, id: shotID)
        await store.waitForPendingWrite(id: shotID)

        // Создаём внешний видеофайл размером сильно больше квоты
        let externalVideoURL = extDir.appendingPathComponent("large.mp4")
        let bigData = Data(repeating: 0xAA, count: 64 * 1024)
        try bigData.write(to: externalVideoURL)
        store.addVideo(url: externalVideoURL, width: 1280, height: 720, duration: 5.0)

        let shotSize = await store.calculateTotalStorageBytes() - Int64(bigData.count)
        let generousInternalQuota = max(shotSize + 4096, 16_384)
        await store.enforceRetentionPolicy(maxAgeDays: 0, maxStorageBytes: generousInternalQuota)

        // Внешнее видео не должно вытеснять внутренний скриншот
        #expect(store.contains(id: shotID))
        #expect(FileManager.default.fileExists(atPath: externalVideoURL.path))
    }
}
