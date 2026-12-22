import Testing
import Foundation
@testable import JustScreenshotApp

@Suite("Permissions, Updater & History Formatting Tests")
struct PermissionsAndUpdaterTests {

    @Test func testPermissionsStatusSummaryWithoutMicrophone() {
        let none = PermissionsMonitor.statusSummary(
            screenRecording: false,
            accessibility: false,
            microphone: false,
            includesMicrophone: false
        )
        #expect(none == .init(grantedCount: 0, totalCount: 2, allGranted: false))

        let screenOnly = PermissionsMonitor.statusSummary(
            screenRecording: true,
            accessibility: false,
            microphone: true,
            includesMicrophone: false
        )
        #expect(screenOnly == .init(grantedCount: 1, totalCount: 2, allGranted: false))

        let all = PermissionsMonitor.statusSummary(
            screenRecording: true,
            accessibility: true,
            microphone: false,
            includesMicrophone: false
        )
        #expect(all == .init(grantedCount: 2, totalCount: 2, allGranted: true))
    }

    @Test func testPermissionsStatusSummaryWithMicrophone() {
        let twoOfThree = PermissionsMonitor.statusSummary(
            screenRecording: true,
            accessibility: true,
            microphone: false,
            includesMicrophone: true
        )
        #expect(twoOfThree == .init(grantedCount: 2, totalCount: 3, allGranted: false))

        let all = PermissionsMonitor.statusSummary(
            screenRecording: true,
            accessibility: true,
            microphone: true,
            includesMicrophone: true
        )
        #expect(all == .init(grantedCount: 3, totalCount: 3, allGranted: true))
    }

    @Test func testHistoryCardFormatDuration() {
        #expect(HistoryCard.formatDuration(0) == "0:00")
        #expect(HistoryCard.formatDuration(65) == "1:05")
        #expect(HistoryCard.formatDuration(3661) == "1:01:01")
        #expect(HistoryCard.formatDuration(-5) == "0:00")
        #expect(HistoryCard.formatDuration(.nan) == "0:00")
        #expect(HistoryCard.formatDuration(.infinity) == "0:00")
    }

    @Test @MainActor func testUpdaterStatusMapping() {
        #expect(!UpdaterManager.isErrorStatus(nil))
        #expect(UpdaterManager.statusMessage(for: nil) == nil)

        #expect(!UpdaterManager.isErrorStatus(.upToDate))
        #expect(UpdaterManager.statusMessage(for: .upToDate) == L("menu.up_to_date"))

        #expect(UpdaterManager.isErrorStatus(.error("Network error")))
        #expect(UpdaterManager.statusMessage(for: .error("Network error")) == "Network error")
    }

    @Test @MainActor func testRecordingFrameRatePersistenceAndNormalization() {
        let suiteName = "com.justscreenshot.tests.fps.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.recordingFrameRate == 60)

        settings.recordingFrameRate = 30
        #expect(settings.recordingFrameRate == 30)

        let reloaded = AppSettings(defaults: defaults)
        #expect(reloaded.recordingFrameRate == 30)

        reloaded.recordingFrameRate = 999
        #expect(reloaded.recordingFrameRate == 60)
    }
}
