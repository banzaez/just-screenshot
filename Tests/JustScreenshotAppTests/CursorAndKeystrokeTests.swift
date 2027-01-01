import Testing
import Foundation
import AppKit
import Carbon
import CoreGraphics
@testable import JustScreenshotApp

@Suite("Smart Zoom & Cursor Tracking Tests")
struct SmartZoomTests {

    @Test func testEmptyCursorTrackDefaultState() {
        let track = CursorTrack()
        let state = track.cameraState(at: 1.0, mode: .continuous)
        #expect(state.focus == CGPoint(x: 0.5, y: 0.5))
        #expect(state.zoom >= 1.20)
    }

    @Test func testCursorTrackInterpolation() {
        let kf1 = CursorKeyframe(timestamp: 0.0, point: CGPoint(x: 0.2, y: 0.2))
        let kf2 = CursorKeyframe(timestamp: 2.0, point: CGPoint(x: 0.8, y: 0.8))
        let track = CursorTrack(keyframes: [kf1, kf2])

        let midState = track.cameraState(at: 1.0, mode: .continuous)
        #expect(abs(midState.focus.x - 0.5) < 0.05)
        #expect(abs(midState.focus.y - 0.5) < 0.05)
        #expect(midState.zoom >= 1.20)
    }

    @Test func testCursorTrackClickZoomPriority() {
        let kf1 = CursorKeyframe(timestamp: 1.0, point: CGPoint(x: 0.3, y: 0.3), isClick: true)
        let track = CursorTrack(keyframes: [kf1])

        let clickState = track.cameraState(at: 1.5, scale: .closeup, mode: .onClicks)
        #expect(clickState.focus == CGPoint(x: 0.3, y: 0.3))
        #expect(clickState.zoom >= 1.45)
    }

    @Test func testCursorTrackClickModeOverviewWhenNoClick() {
        let kf1 = CursorKeyframe(timestamp: 1.0, point: CGPoint(x: 0.3, y: 0.3), isClick: true)
        let track = CursorTrack(keyframes: [kf1])

        let state = track.cameraState(at: 5.0, mode: .onClicks)
        #expect(state.zoom == 1.0)
    }

    @Test func testCursorTrackCodablePreservesClickIndex() throws {
        let kf1 = CursorKeyframe(timestamp: 0.5, point: CGPoint(x: 0.4, y: 0.6), isClick: true)
        let kf2 = CursorKeyframe(timestamp: 2.0, point: CGPoint(x: 0.8, y: 0.8), isClick: false)
        let original = CursorTrack(keyframes: [kf1, kf2])

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(CursorTrack.self, from: data)

        let state = decoded.cameraState(at: 0.8, scale: .closeup, mode: .onClicks)
        #expect(state.focus == CGPoint(x: 0.4, y: 0.6))
        #expect(state.zoom >= 1.45)
    }

    @Test func testCursorTrackSustainedIdleNoFalseTriggerOnRevisit() {
        let track = CursorTrack(keyframes: [
            CursorKeyframe(timestamp: 0.0, point: CGPoint(x: 0.2, y: 0.2)),
            CursorKeyframe(timestamp: 1.2, point: CGPoint(x: 0.8, y: 0.8)),
            CursorKeyframe(timestamp: 2.1, point: CGPoint(x: 0.2, y: 0.2)),
            CursorKeyframe(timestamp: 4.8, point: CGPoint(x: 0.2, y: 0.2))
        ])

        let revisitState = track.cameraState(at: 2.2, scale: .balanced, mode: .continuous, autoZoomOutOnIdle: true)
        #expect(revisitState.zoom >= 1.20)

        let idleState = track.cameraState(at: 4.8, scale: .balanced, mode: .continuous, autoZoomOutOnIdle: true)
        #expect(abs(idleState.zoom - 1.0) < 0.001)
    }

    @Test func testCursorTrackSmoothClickTransitions() {
        let track = CursorTrack(keyframes: [
            CursorKeyframe(timestamp: 1.0, point: CGPoint(x: 0.1, y: 0.9), isClick: true)
        ])

        let atStart = track.cameraState(at: 1.0, scale: .closeup, mode: .onClicks)
        #expect(atStart.focus == CGPoint(x: 0.5, y: 0.5))
        #expect(atStart.zoom == 1.0)

        let midRampIn = track.cameraState(at: 1.125, scale: .closeup, mode: .onClicks)
        #expect(midRampIn.zoom > 1.05 && midRampIn.zoom < 1.45)
        #expect(midRampIn.focus.x < 0.49 && midRampIn.focus.x > 0.11)

        let atHold = track.cameraState(at: 1.6, scale: .closeup, mode: .onClicks)
        #expect(atHold.focus == CGPoint(x: 0.1, y: 0.9))
        #expect(abs(atHold.zoom - 1.5) < 0.001)

        let midRampOut = track.cameraState(at: 2.4, scale: .closeup, mode: .onClicks)
        #expect(midRampOut.zoom > 1.05 && midRampOut.zoom < 1.45)
    }

    @Test func testCursorTrackRapidConsecutiveClicksNoSnapBack() {
        let track = CursorTrack(keyframes: [
            CursorKeyframe(timestamp: 1.0, point: CGPoint(x: 0.2, y: 0.2), isClick: true),
            CursorKeyframe(timestamp: 1.8, point: CGPoint(x: 0.8, y: 0.8), isClick: true)
        ])

        let atSecondClick = track.cameraState(at: 1.8, scale: .closeup, mode: .onClicks)
        #expect(abs(atSecondClick.zoom - 1.5) < 0.001)
        #expect(abs(atSecondClick.focus.x - 0.2) < 0.001)

        let midTransition = track.cameraState(at: 1.925, scale: .closeup, mode: .onClicks)
        #expect(abs(midTransition.zoom - 1.5) < 0.001)
        #expect(abs(midTransition.focus.x - 0.5) < 0.01)
    }

    @Test func testKeystrokeTrackActiveTimingAndFade() {
        let track = KeystrokeTrack(events: [
            KeystrokeEvent(timestamp: 1.0, text: "⌘ C"),
            KeystrokeEvent(timestamp: 3.0, text: "⌘ V")
        ])

        #expect(track.activeKeystroke(at: 0.5) == nil)

        let active = track.activeKeystroke(at: 1.5)
        #expect(active?.text == "⌘ C")
        #expect(active?.alpha == 1.0)

        let fading = track.activeKeystroke(at: 2.2)
        #expect(fading?.text == "⌘ C")
        #expect((fading?.alpha ?? 0) > 0.1 && (fading?.alpha ?? 1) < 0.9)

        #expect(track.activeKeystroke(at: 2.5) == nil)
        #expect(track.activeKeystroke(at: 3.1)?.text == "⌘ V")
    }

    @Test func testKeystrokeFilterAndSmartZoomAvoidance() {
        let track = KeystrokeTrack(events: [
            KeystrokeEvent(timestamp: 1.0, text: "⌘ C"),
            KeystrokeEvent(timestamp: 1.3, text: "A")
        ])

        #expect(track.activeKeystroke(at: 1.4, filter: .all)?.text == "A")
        #expect(track.activeKeystroke(at: 1.4, filter: .shortcutsOnly)?.text == "⌘ C")

        #expect(KeystrokePosition.bottomCenter.resolved(cameraFocus: CGPoint(x: 0.5, y: 0.88), cameraZoom: 1.35) == .topCenter)
        #expect(KeystrokePosition.topCenter.resolved(cameraFocus: CGPoint(x: 0.5, y: 0.12), cameraZoom: 1.35) == .bottomCenter)
        #expect(KeystrokePosition.bottomLeft.resolved(cameraFocus: CGPoint(x: 0.8, y: 0.88), cameraZoom: 1.35) == .bottomLeft)
        #expect(KeystrokePosition.bottomLeft.resolved(cameraFocus: CGPoint(x: 0.2, y: 0.9), cameraZoom: 1.0) == .bottomLeft)
    }

    @Test func testCursorTrackActiveClickRipples() {
        let track = CursorTrack(keyframes: [
            CursorKeyframe(timestamp: 1.0, point: CGPoint(x: 0.2, y: 0.3), isClick: true, isRightClick: false),
            CursorKeyframe(timestamp: 1.2, point: CGPoint(x: 0.8, y: 0.7), isClick: true, isRightClick: true)
        ])

        #expect(track.activeClickRipples(at: 0.9).isEmpty)

        let both = track.activeClickRipples(at: 1.3)
        #expect(both.count == 2)
        let hasLeft = both.contains(where: { !$0.isRightClick && abs($0.point.x - 0.2) < 0.001 })
        let hasRight = both.contains(where: { $0.isRightClick && abs($0.point.x - 0.8) < 0.001 })
        #expect(hasLeft)
        #expect(hasRight)

        let onlySecond = track.activeClickRipples(at: 1.55)
        #expect(onlySecond.count == 1)
        #expect(onlySecond[0].isRightClick)

        #expect(track.activeClickRipples(at: 2.0).isEmpty)
    }

    @Test func testKeystrokeTypingEffectsAtCursor() {
        let cursorTrack = CursorTrack(keyframes: [
            CursorKeyframe(timestamp: 1.0, point: CGPoint(x: 0.3, y: 0.4), isClick: false),
            CursorKeyframe(timestamp: 2.0, point: CGPoint(x: 0.6, y: 0.4), isClick: false)
        ])
        let keyTrack = KeystrokeTrack(events: [
            KeystrokeEvent(timestamp: 1.0, text: "A"),
            KeystrokeEvent(timestamp: 1.2, text: "⌘ C")
        ])

        let effects = keyTrack.activeTypingEffects(at: 1.25, cursorTrack: cursorTrack)
        #expect(effects.count == 1)
        #expect(abs(effects[0].point.x - 0.3) < 0.001)
        #expect(effects[0].progress > 0.5 && effects[0].progress < 0.6)
        #expect(keyTrack.activeTypingEffects(at: 2.0, cursorTrack: cursorTrack).isEmpty)
    }

    @Test func testVideoEditorStatePersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VideoEdits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let videoURL = tempDir.appendingPathComponent("clip.mp4")
        let anno = SavedVideoAnnotation(
            id: UUID(),
            rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.25),
            rotationAngle: 12
        )
        let state = VideoEditorState(
            trimStart: 1.2,
            trimEnd: 4.5,
            hasUserEditedTrim: true,
            playbackRate: 1.5,
            cropRect: CGRect(x: 0.05, y: 0.05, width: 0.9, height: 0.9),
            isSmartZoomEnabled: true,
            smartZoomScale: .closeup,
            smartZoomMode: .continuous,
            autoZoomOutOnIdle: false,
            blurStyle: .darkGlass,
            blurIntensity: .heavy,
            annotations: [anno],
            isKeystrokesEnabled: true,
            keystrokeFilter: .shortcutsOnly,
            keystrokePosition: .bottomRight,
            keystrokeSize: .large,
            isTypingHighlightEnabled: true,
            isClickHighlightsEnabled: true
        )

        VideoEditorStateStore.save(state, forVideoURL: videoURL)
        let loaded = try #require(VideoEditorStateStore.load(forVideoURL: videoURL))
        #expect(loaded == state)
    }
}

@Suite("Keystroke Formatter Tests", .serialized)
struct KeystrokeFormatterTests {
    private func makeKeyEvent(
        type: NSEvent.EventType = .keyDown,
        keyCode: Int,
        characters: String = "",
        charactersIgnoringModifiers: String? = nil,
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters,
            isARepeat: false,
            keyCode: UInt16(keyCode)
        )
    }

    @Test @MainActor func testUsesActiveKeyboardLayoutCharacters() throws {
        let russianA = try #require(makeKeyEvent(keyCode: kVK_ANSI_A, characters: "ф"))
        #expect(KeystrokeFormatter.format(event: russianA) == "Ф")

        let russianSemicolon = try #require(makeKeyEvent(keyCode: kVK_ANSI_Semicolon, characters: "ж"))
        #expect(KeystrokeFormatter.format(event: russianSemicolon) == "Ж")

        let russianCmdC = try #require(makeKeyEvent(keyCode: kVK_ANSI_C, characters: "с", modifiers: [.command]))
        #expect(KeystrokeFormatter.format(event: russianCmdC) == "⌘ С")

        let russianCtrlC = try #require(makeKeyEvent(
            keyCode: kVK_ANSI_C,
            characters: "\u{03}",
            charactersIgnoringModifiers: "с",
            modifiers: [.control]
        ))
        #expect(KeystrokeFormatter.format(event: russianCtrlC) == "⌃ С")

        let shiftExclamation = try #require(makeKeyEvent(
            keyCode: kVK_ANSI_1,
            characters: "!",
            charactersIgnoringModifiers: "1",
            modifiers: [.shift]
        ))
        #expect(KeystrokeFormatter.format(event: shiftExclamation) == "⇧ !")
    }

    @Test @MainActor func testPreservesSpecialAndLocalizedKeys() throws {
        let manager = LocalizationManager.shared
        let previousLanguage = manager.currentLanguage
        defer { manager.setLanguage(previousLanguage) }

        manager.setLanguage(.russian)
        let space = try #require(makeKeyEvent(keyCode: kVK_Space, characters: " "))
        #expect(KeystrokeFormatter.format(event: space) == L("keystroke.space"))

        let f5 = try #require(makeKeyEvent(keyCode: kVK_F5, characters: "\u{F708}"))
        #expect(KeystrokeFormatter.format(event: f5) == "F5")

        let delete = try #require(makeKeyEvent(keyCode: kVK_Delete, characters: "\u{7F}"))
        #expect(KeystrokeFormatter.format(event: delete) == "⌫ Delete")
    }

    @Test @MainActor func testModifierReleaseDoesNotOverwriteChord() throws {
        let releaseAll = try #require(makeKeyEvent(type: .flagsChanged, keyCode: kVK_Command, modifiers: []))
        _ = KeystrokeFormatter.format(event: releaseAll)

        let pressCmd = try #require(makeKeyEvent(type: .flagsChanged, keyCode: kVK_Command, modifiers: [.command]))
        #expect(KeystrokeFormatter.format(event: pressCmd) == "⌘")

        let pressCmdShift = try #require(makeKeyEvent(type: .flagsChanged, keyCode: kVK_Shift, modifiers: [.command, .shift]))
        #expect(KeystrokeFormatter.format(event: pressCmdShift) == "⇧ ⌘")

        let pressS = try #require(makeKeyEvent(keyCode: kVK_ANSI_S, characters: "s", modifiers: [.command, .shift]))
        #expect(KeystrokeFormatter.format(event: pressS) == "⇧ ⌘ S")

        let releaseShift = try #require(makeKeyEvent(type: .flagsChanged, keyCode: kVK_Shift, modifiers: [.command]))
        #expect(KeystrokeFormatter.format(event: releaseShift) == nil)
    }

    @Test @MainActor func testVideoEditorModelUndoRedoAndTrimHelpers() {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("TestUndo-\(UUID().uuidString).mp4")
        let model = VideoEditorModel(videoURL: tempURL, cursorTrack: CursorTrack(), keystrokeTrack: KeystrokeTrack())
        defer { model.cleanup() }

        model.duration = 10.0
        model.trimStart = 0.0
        model.trimEnd = 10.0
        model.currentTime = 2.5

        #expect(!model.canUndo)
        #expect(!model.canRedo)

        model.setTrimInAtPlayhead()
        #expect(model.trimStart == 2.5)
        #expect(model.hasUserEditedTrim)
        #expect(model.canUndo)

        model.currentTime = 7.5
        model.setTrimOutAtPlayhead()
        #expect(model.trimEnd == 7.5)

        model.addAnnotation(type: .blur)
        #expect(model.annotations.count == 1)

        model.undo()
        #expect(model.annotations.isEmpty)
        #expect(model.canRedo)

        model.undo()
        #expect(model.trimEnd == 10.0)

        model.redo()
        #expect(model.trimEnd == 7.5)

        model.resetTrim()
        #expect(model.trimStart == 0.0)
        #expect(model.trimEnd == 10.0)
        #expect(!model.hasUserEditedTrim)
    }

    @Test @MainActor func cursorAndKeystrokeAlignStartUptimeClampsNonNegative() {
        let cursor = CursorTrackRecorder.shared
        cursor.start(recordingRect: CGRect(x: 0, y: 0, width: 100, height: 100))
        cursor.alignStartUptime(to: ProcessInfo.processInfo.systemUptime + 10.0)
        let cursorTrack = cursor.stop()
        #expect(cursorTrack.keyframes.allSatisfy { $0.timestamp >= 0 })

        let keys = KeystrokeTrackRecorder.shared
        keys.start()
        keys.alignStartUptime(to: ProcessInfo.processInfo.systemUptime + 10.0)
        let keyTrack = keys.stop()
        #expect(keyTrack.events.allSatisfy { $0.timestamp >= 0 })
    }
}
