import Testing
import Foundation
import SwiftUI
import AppKit
import Carbon
import CoreGraphics
@testable import JustScreenshotApp

@Suite("Capture Geometry, Sampler & Shortcuts Tests")
struct CaptureAndGeometryTests {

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

    @Test @MainActor func testAppSettingsConflictDetectionIsolated() {
        let suiteName = "com.justscreenshot.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.shortcutHistory == nil)

        let conflictWithWindow = settings.shortcutWindow!
        #expect(settings.hasConflict(conflictWithWindow, excludingTargetID: "primary:area"))
        #expect(!settings.hasConflict(conflictWithWindow, excludingTargetID: "primary:window"))

        settings.shortcutAreaAlt = ShortcutKey(keyCode: UInt32(kVK_ANSI_9), keyChar: "9", modifiers: UInt32(cmdKey | optionKey))
        let dupAlt = ShortcutKey(keyCode: UInt32(kVK_ANSI_9), keyChar: "9", modifiers: UInt32(cmdKey | optionKey))
        #expect(settings.hasConflict(dupAlt, excludingTargetID: "primary:history"))
        #expect(!settings.hasConflict(dupAlt, excludingTargetID: "alt:area"))

        settings.shortcutHistory = ShortcutKey(keyCode: UInt32(kVK_ANSI_H), keyChar: "H", modifiers: UInt32(cmdKey | optionKey))
        #expect(settings.shortcutHistory != nil)
        settings.resetHotkeysToDefaults()
        #expect(settings.shortcutHistory == nil)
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

    @Test @MainActor func testAppSettingsClearedPrimaryShortcutPersists() {
        let suiteName = "com.justscreenshot.test.cleared.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.shortcutArea != nil)

        settings.shortcutArea = nil
        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.shortcutArea == nil)

        reloaded.resetHotkeysToDefaults()
        #expect(reloaded.shortcutArea == AppSettings.DefaultShortcuts.area)
    }

    @Test @MainActor func testAppSettingsSystemScreenshotConflictDetection() {
        let suiteName = "com.justscreenshot.test.sysconflict.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(AppSettings.isSystemScreenshotShortcut(AppSettings.DefaultShortcuts.area))
        #expect(AppSettings.isSystemScreenshotShortcut(AppSettings.DefaultShortcuts.window))
        #expect(AppSettings.isSystemScreenshotShortcut(AppSettings.DefaultShortcuts.recording))
        #expect(!AppSettings.isSystemScreenshotShortcut(AppSettings.DefaultShortcuts.ocr))
        #expect(settings.hasSystemScreenshotConflict)

        settings.shortcutArea = nil
        settings.shortcutWindow = nil
        settings.shortcutRecording = nil
        #expect(!settings.hasSystemScreenshotConflict)
    }

    @Test @MainActor func testAppSettingsHUDFormatAndOnboardingPersistence() {
        let suiteName = "com.justscreenshot.test.hudfmt.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.showQuickAccessHUD == true)
        #expect(settings.hudLifetimeSeconds == 9)
        #expect(settings.defaultExportFormat == .png)
        #expect(settings.hasCompletedOnboarding == false)

        settings.showQuickAccessHUD = false
        settings.hudLifetimeSeconds = 0
        settings.defaultExportFormat = .webp
        settings.hasCompletedOnboarding = true

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.showQuickAccessHUD == false)
        #expect(reloaded.hudLifetimeSeconds == 0)
        #expect(reloaded.defaultExportFormat == .webp)
        #expect(reloaded.hasCompletedOnboarding == true)
    }
}
