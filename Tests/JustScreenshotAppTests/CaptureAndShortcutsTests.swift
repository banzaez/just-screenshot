import Testing
import Foundation
import SwiftUI
import AppKit
import Carbon
import CoreGraphics
@testable import JustScreenshotApp

@Suite("Capture Geometry, Sampler & Shortcuts Tests")
struct CaptureAndGeometryTests {

    @Test func pinCascadeFitsVisibleScreen() {
        for screen in [
            NSRect(x: 0, y: 0, width: 1280, height: 800),
            NSRect(x: -800, y: -120, width: 800, height: 1280)
        ] {
            let size = NSSize(width: screen.width * 0.6, height: screen.height * 0.6)
            let origins = (0...8).map { AppWindowManager.pinOrigin(size: size, visible: screen, index: $0) }
            #expect(origins[0] == origins[8])
            for index in 0..<8 {
                let frame = NSRect(origin: origins[index], size: size)
                #expect(screen.contains(frame))
                if index > 0 {
                    #expect(origins[index].x > origins[index - 1].x)
                    #expect(origins[index].y < origins[index - 1].y)
                }
            }
        }
    }

    @Test func testScreenPixelSamplerReadsExactRGB() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let ctx = try #require(CGContext(
            data: nil,
            width: 4,
            height: 4,
            bitsPerComponent: 8,
            bytesPerRow: 16,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ))
        ctx.setFillColor(CGColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 4))

        let cgImage = try #require(ctx.makeImage())
        let sampler = ScreenPixelSampler(image: cgImage)
        let bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        let hex = sampler.getPixelHex(at: CGPoint(x: 2, y: 2), viewBounds: bounds)
        #expect(hex == "#FF0000")

        let sample = try #require(sampler.getPixelSample(at: CGPoint(x: 2, y: 2), viewBounds: bounds))
        #expect(sample.hex == "#FF0000")
        #expect(sample.r == 255 && sample.g == 0 && sample.b == 0)
        #expect(sample.cgColor.components?.prefix(3) == [1.0, 0.0, 0.0])

        let loupe = try #require(sampler.makeLoupeImage(at: CGPoint(x: 2, y: 2), viewBounds: bounds, gridRadius: 7))
        #expect(loupe.width == 15)
        #expect(loupe.height == 15)
        let loupeSampler = ScreenPixelSampler(image: loupe)
        #expect(loupeSampler.getPixelHex(at: CGPoint(x: 7.5, y: 7.5), viewBounds: CGRect(x: 0, y: 0, width: 15, height: 15)) == "#FF0000")
        #expect(loupeSampler.getPixelHex(at: CGPoint(x: 0.5, y: 0.5), viewBounds: CGRect(x: 0, y: 0, width: 15, height: 15)) == "#181818")
    }

    @Test func testScreenPixelSampler24BitStrideAndEdgeClamping() throws {
        let bytesPerRow = 8
        let height = 2
        let bytes: [UInt8] = [
            0x12, 0x34, 0x56, 0xAA, 0xBB, 0xCC, 0x00, 0x00,
            0x10, 0x20, 0x30, 0xDE, 0xAD, 0xBE, 0x00, 0x00
        ]
        let cfData = CFDataCreate(nil, bytes, bytes.count)!
        let provider = try #require(CGDataProvider(data: cfData))
        let cgImage = try #require(CGImage(
            width: 2,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 24,
            bytesPerRow: bytesPerRow,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        ))

        let sampler = ScreenPixelSampler(image: cgImage)
        let topLeft = sampler.getPixelHex(at: CGPoint(x: 0.1, y: 0.1), viewBounds: CGRect(x: 0, y: 0, width: 10, height: 10))
        let bottomRightEdge = sampler.getPixelHex(at: CGPoint(x: 10.0, y: 10.0), viewBounds: CGRect(x: 0, y: 0, width: 10, height: 10))
        let outOfBounds = sampler.getPixelHex(at: CGPoint(x: 15.0, y: -5.0), viewBounds: CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(topLeft == "#123456")
        #expect(bottomRightEdge == "#DEADBE")
        #expect(outOfBounds == nil)
    }

    @Test @MainActor func testScreenCoordinateSpaceRoundTrip() {
        let primaryHeight: CGFloat = 1080
        let quartz = CGRect(x: 120, y: 80, width: 400, height: 300)
        let appKit = ScreenCoordinateSpace.appKitRect(fromQuartz: quartz, primaryHeight: primaryHeight)
        #expect(appKit == CGRect(x: 120, y: 700, width: 400, height: 300))

        let backToQuartz = ScreenCoordinateSpace.quartzRect(fromAppKit: appKit, primaryHeight: primaryHeight)
        #expect(backToQuartz == quartz)
    }

    @Test func testShortcutKeyNamesEqualityProtectedAndSwiftUIMapping() {
        #expect(ShortcutKey.isFunctionKey(122))
        #expect(ShortcutKey.isFunctionKey(96))
        #expect(ShortcutKey.isFunctionKey(111))
        #expect(ShortcutKey.isFunctionKey(80))

        let f1 = ShortcutKey(keyCode: 122, keyChar: "\u{F704}", modifiers: 0)
        #expect(f1.keySymbols == ["F1"])
        #expect(f1.swiftUIKeyboardShortcut == nil)

        let pageUp = ShortcutKey(keyCode: 116, keyChar: "", modifiers: 256)
        #expect(pageUp.keySymbols == ["⌘", "⇞ PgUp"])

        let numpadPlus = ShortcutKey(keyCode: 69, keyChar: "+", modifiers: 0)
        #expect(ShortcutKey.canBeUsedWithoutModifiers(69))
        #expect(numpadPlus.keySymbols == ["Num +"])

        let qRussian = ShortcutKey(keyCode: 12, keyChar: "й", modifiers: UInt32(cmdKey | shiftKey) | UInt32(alphaLock))
        let qEnglish = ShortcutKey(keyCode: 12, keyChar: "Q", modifiers: UInt32(cmdKey | shiftKey))
        #expect(qRussian == qEnglish)
        #expect(qRussian.keySymbols == ["⇧", "⌘", "Q"])
        #expect(qRussian.swiftUIKeyboardShortcut?.key == "q")

        #expect(ShortcutKey.isProtectedSystemShortcut(keyCode: UInt32(kVK_ANSI_Q), modifiers: UInt32(cmdKey)))
        #expect(!ShortcutKey.isProtectedSystemShortcut(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(cmdKey | shiftKey)))
    }

    @Test @MainActor func testSingleShortcutPersistsAcrossLaunches() {
        let suiteName = "com.justscreenshot.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.captureShortcut == AppSettings.defaultCaptureShortcut)
        let custom = ShortcutKey(keyCode: UInt32(kVK_F8), modifiers: 0)
        settings.captureShortcut = custom
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.captureShortcut == custom)
        reloaded.captureShortcut = AppSettings.defaultCaptureShortcut
        #expect(AppSettings(defaults: defaults).captureShortcut == AppSettings.defaultCaptureShortcut)
    }

    @Test @MainActor func testAppSettingsRecordingPrivacyAndAudioPersistence() {
        let suiteName = "com.justscreenshot.test.rec.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.recordKeystrokes == true)
        #expect(settings.recordSystemAudio == false)
        #expect(settings.recordMicrophone == false)

        settings.recordKeystrokes = false
        settings.recordSystemAudio = true
        settings.recordMicrophone = true

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.recordKeystrokes == false)
        #expect(reloaded.recordSystemAudio == true)
        #expect(reloaded.recordMicrophone == true)
    }

    @Test @MainActor func testZoomLabelAndPaletteColorsMatch() {
        #expect(AnnotationFormatting.zoomLabel(1.5) == "1.5×")
        #expect(AnnotationFormatting.zoomLabel(2.0) == "2×")
        #expect(AnnotationFormatting.zoomLabel(2.5) == "2.5×")
        #expect(AnnotationFormatting.zoomLabel(3.0) == "3×")

        let srgbRed = Color(.sRGB, red: 1.0, green: 0.23, blue: 0.19, opacity: 1.0)
        #expect(EditorPalette.colorsMatch(.red, .red))
        #expect(!EditorPalette.colorsMatch(srgbRed, .blue))
    }

    @Test @MainActor func testLegacyShortcutsDoNotOverrideCapturePalette() {
        let suiteName = "com.justscreenshot.test.cleared.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: "settings_shortcut_area_cleared")
        defaults.set(try? JSONEncoder().encode(ShortcutKey(keyCode: UInt32(kVK_F9), modifiers: 0)),
                     forKey: "settings_shortcut_window")
        #expect(AppSettings(defaults: defaults).captureShortcut == AppSettings.defaultCaptureShortcut)
    }

    @Test @MainActor func testAppSettingsSystemScreenshotConflictDetection() {
        for code in [kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5] {
            #expect(AppSettings.isSystemScreenshotShortcut(ShortcutKey(keyCode: UInt32(code))))
        }
        #expect(!AppSettings.isSystemScreenshotShortcut(AppSettings.defaultCaptureShortcut))
    }

    @Test @MainActor func testAppSettingsHUDFormatAndOnboardingPersistence() {
        let suiteName = "com.justscreenshot.test.hudfmt.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.showQuickAccessHUD == true)
        #expect(settings.hudLifetimeSeconds == 9)
        #expect(settings.defaultExportFormat == .png)
        #expect(settings.autoSaveCaptures == false)
        #expect(settings.hasCompletedOnboarding == false)

        settings.showQuickAccessHUD = false
        settings.hudLifetimeSeconds = 0
        settings.defaultExportFormat = .webp
        settings.autoSaveCaptures = true
        settings.hasCompletedOnboarding = true

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.showQuickAccessHUD == false)
        #expect(reloaded.hudLifetimeSeconds == 0)
        #expect(reloaded.defaultExportFormat == .webp)
        #expect(reloaded.autoSaveCaptures == true)
        #expect(reloaded.hasCompletedOnboarding == true)
    }

    @Test @MainActor func testImageExporterFormatsAndReadableFilenames() throws {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let ctx = try #require(CGContext(
            data: nil,
            width: 32,
            height: 24,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 0.8))
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 24))
        let cgImage = try #require(ctx.makeImage())
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: 32, height: 24))

        let pngData = try #require(ImageExporter.encode(cgImage, format: .png))
        #expect(pngData.count > 8)
        #expect(Array(pngData.prefix(4)) == [0x89, 0x50, 0x4E, 0x47])

        let jpegData = try #require(ImageExporter.encode(cgImage, format: .jpeg, quality: 0.85))
        #expect(jpegData.count > 4)
        #expect(Array(jpegData.prefix(3)) == [0xFF, 0xD8, 0xFF])

        let webpData = try #require(ImageExporter.encode(cgImage, format: .webp, quality: 0.85))
        #expect(webpData.count > 12)
        #expect(String(data: webpData.prefix(4), encoding: .ascii) == "RIFF")
        #expect(String(data: webpData.subdata(in: 8..<12), encoding: .ascii) == "WEBP")

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("JustScreenshotExportTest-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        for (ext, expectedPrefix) in [("png", [UInt8(0x89), 0x50, 0x4E, 0x47]),
                                      ("jpg", [UInt8(0xFF), 0xD8, 0xFF]),
                                      ("webp", Array("RIFF".utf8))] {
            let fileURL = tempDir.appendingPathComponent("sample.\(ext)")
            #expect(ImageExporter.saveImage(nsImage, to: fileURL))
            let written = try Data(contentsOf: fileURL)
            #expect(Array(written.prefix(expectedPrefix.count)) == expectedPrefix)
        }

        let components = DateComponents(calendar: Calendar(identifier: .gregorian),
                                        timeZone: TimeZone.current,
                                        year: 2026, month: 12, day: 30,
                                        hour: 20, minute: 5, second: 9)
        let date = try #require(components.date)
        #expect(ImageExporter.formattedFilename(prefix: "Screenshot", format: .png, date: date) == "Screenshot 2026-12-30 20.05.09.png")
        #expect(ImageExporter.formattedFilename(prefix: "Annotated", format: .jpeg, date: date) == "Annotated 2026-12-30 20.05.09.jpg")
        #expect(ImageExporter.formattedFilename(prefix: "Shot", format: .webp, date: date) == "Shot 2026-12-30 20.05.09.webp")
    }

    @Test @MainActor func testURLCommandRouterAndRetentionSettingsPersistence() throws {
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://capture"))) == .captureArea(delaySeconds: 0))
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://area?delay=5"))) == .captureArea(delaySeconds: 5))
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://capture?delay=99"))) == .captureArea(delaySeconds: 30))
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://window"))) == .captureWindow)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://screen"))) == .captureScreen)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://ocr"))) == .captureText)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://repeat"))) == .repeatLast)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://record"))) == .record)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://history"))) == .openHistory)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://settings"))) == .openSettings)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://clipboard"))) == .editClipboard)
        #expect(URLCommandRouter.parse(try #require(URL(string: "JUSTSCREENSHOT://palette"))) == .togglePalette)
        #expect(URLCommandRouter.parse(try #require(URL(string: "https://example.com/capture"))) == nil)
        #expect(URLCommandRouter.parse(try #require(URL(string: "justscreenshot://unknown"))) == nil)

        let suiteName = "com.justscreenshot.test.retention.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.historyMaxAgeDays == 0)
        #expect(settings.historyMaxStorageGB == 0)

        settings.historyMaxAgeDays = 30
        settings.historyMaxStorageGB = 2
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.historyMaxAgeDays == 30)
        #expect(reloaded.historyMaxStorageGB == 2)
    }
}

extension CaptureAndGeometryTests {
    @Test @MainActor func previewTimeoutRespectsNeverAfterHoverAndOCR() {
        #expect(HUDStackManager.dismissalDelay(seconds: 0, afterInteraction: false) == nil)
        #expect(HUDStackManager.dismissalDelay(seconds: 0, afterInteraction: true) == nil)
        #expect(HUDStackManager.dismissalDelay(seconds: 9, afterInteraction: false) == .seconds(9))
        #expect(HUDStackManager.dismissalDelay(seconds: 9, afterInteraction: true) == .seconds(3))
    }
}

extension CaptureAndGeometryTests {
    @Test func paletteNumberRowAndKeypadMatch() {
        let row = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8]
        let pad = [kVK_ANSI_Keypad1, kVK_ANSI_Keypad2, kVK_ANSI_Keypad3, kVK_ANSI_Keypad4,
                   kVK_ANSI_Keypad5, kVK_ANSI_Keypad6, kVK_ANSI_Keypad7, kVK_ANSI_Keypad8]
        let expected: [CapturePalette.Action] = [.select(.area), .select(.window), .select(.text),
                                               .select(.color), .select(.video), .screen, .repeatLast, .history]
        for codes in [row, pad] {
            #expect(codes.compactMap { CapturePalette.Action.numberKey(UInt16($0)) } == expected)
        }
        #expect(CapturePalette.Action.numberKey(UInt16(kVK_ANSI_9)) == nil)
        #expect(CapturePalette.Action.numberKey(UInt16(kVK_ANSI_Keypad0)) == nil)
    }

    @Test @MainActor func capturePaletteLayoutSwitchingAndDrag() throws {
        _ = NSApplication.shared
        let screen = try #require(NSScreen.main)
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        var result: CGRect?
        var cancelled = false
        let view = AreaSelectionNSView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screen: screen, mode: .areaOnly, visibleWindows: [],
            onCompleteRect: { result = $0 }, onCompleteWindow: { _ in },
            onCancel: { cancelled = true }
        )
        window.contentView = view
        let state = CapturePaletteState()
        var actions: [CapturePalette.Action] = []
        view.installPalette(state) { [weak view] action in
            actions.append(action)
            if case .select(let tool) = action { state.tool = tool }
            view?.refreshPalette()
        }
        let bar = try #require(view.paletteView)
        #expect(bar.frame.width > 0 && bar.frame.height > 0)
        #expect(view.bounds.contains(bar.frame))
        let initialY = bar.frame.midY
        state.atBottom = true
        view.refreshPalette()
        #expect(bar.frame.midY < initialY)

        func press(_ code: Int, modifiers: NSEvent.ModifierFlags = [], repeated: Bool = false) throws {
            let event = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "", isARepeat: repeated, keyCode: UInt16(code)
            ))
            view.keyDown(with: event)
        }
        try press(kVK_ANSI_Keypad5, modifiers: .numericPad)
        #expect(state.tool == .video)
        try press(kVK_ANSI_3)
        #expect(state.tool == .text)
        try press(kVK_ANSI_6, repeated: true)
        #expect(actions.count == 2)
        try press(kVK_ANSI_8)
        #expect(actions.last == .history)
        try press(kVK_ANSI_1)
        #expect(state.tool == .area)
        let space = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: " ",
            charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49
        ))
        view.keyDown(with: space)
        #expect(state.tool == .window)
        view.keyDown(with: space)
        #expect(state.tool == .area)

        func mouse(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }
        let center = CGPoint(x: bar.frame.midX, y: bar.frame.midY)
        view.mouseDown(with: try mouse(.leftMouseDown, center))
        view.mouseUp(with: try mouse(.leftMouseUp, center))
        #expect(!cancelled && result == nil)

        let start = CGPoint(x: 40, y: view.bounds.midY)
        let end = CGPoint(x: 220, y: start.y + 90)
        view.mouseDown(with: try mouse(.leftMouseDown, start))
        view.mouseDragged(with: try mouse(.leftMouseDragged, end))
        #expect(bar.isHidden)
        try press(kVK_ANSI_5)
        #expect(state.tool == .area)
        view.mouseUp(with: try mouse(.leftMouseUp, end))
        #expect(result?.size == CGSize(width: 180, height: 90))
        view.resetOverlayState()
        #expect(view.paletteView == nil && bar.superview == nil)
    }

    @Test func sanitizedDragFilenamePreventsPathTraversal() {
        #expect(ImageExporter.sanitizedDragFilename("../secret") == "secret")
        #expect(ImageExporter.sanitizedDragFilename("../../etc/passwd") == "passwd")
        #expect(ImageExporter.sanitizedDragFilename("foo/bar:baz") == "barbaz")
        #expect(ImageExporter.sanitizedDragFilename("..") == "Screenshot")
        #expect(ImageExporter.sanitizedDragFilename("") == "Screenshot")
        #expect(ImageExporter.sanitizedDragFilename("My Shot") == "My Shot")
    }

    @Test @MainActor func urlCommandRouterRespectsEnableSetting() {
        let previous = AppSettings.shared.enableURLSchemeCommands
        defer { AppSettings.shared.enableURLSchemeCommands = previous }

        AppSettings.shared.enableURLSchemeCommands = false
        let url = URL(string: "justscreenshot://settings")!
        #expect(!URLCommandRouter.handle(url))
    }

    @Test func textRecognizerValidatesMastercard2SeriesLuhn() {
        // Валидный тестовый Mastercard 2-series (проходит алгоритм Луна)
        #expect(TextRecognizer.passesLuhnCheck("2221 0000 0000 0009"))
    }
}
