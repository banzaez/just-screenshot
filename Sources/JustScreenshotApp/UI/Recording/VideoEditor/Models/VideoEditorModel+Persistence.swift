import SwiftUI
import AVKit
import Combine
import Observation

extension VideoEditorModel {
    func loadPersistedStateOrDefaults() {
        isRestoringState = true
        defer { isRestoringState = false }

        if let saved = VideoEditorStateStore.load(forVideoURL: videoURL) {
            trimStart = saved.trimStart
            trimEnd = saved.trimEnd
            hasUserEditedTrim = saved.hasUserEditedTrim
            playbackRate = saved.playbackRate
            cropRect = saved.cropRect
            isSmartZoomEnabled = saved.isSmartZoomEnabled
            smartZoomScale = saved.smartZoomScale
            smartZoomMode = saved.smartZoomMode
            autoZoomOutOnIdle = saved.autoZoomOutOnIdle
            blurStyle = saved.blurStyle
            blurIntensity = saved.blurIntensity
            annotations = saved.annotations.map { $0.toAnnotationItem() }
            isKeystrokesEnabled = saved.isKeystrokesEnabled
            keystrokeFilter = saved.keystrokeFilter
            keystrokePosition = saved.keystrokePosition
            keystrokeSize = saved.keystrokeSize
            isTypingHighlightEnabled = saved.isTypingHighlightEnabled
            isClickHighlightsEnabled = saved.isClickHighlightsEnabled
        } else {
            playbackRate = EditorPreferences.videoPlaybackRate
            isSmartZoomEnabled = EditorPreferences.videoSmartZoomEnabled
            smartZoomScale = EditorPreferences.videoSmartZoomScale
            smartZoomMode = EditorPreferences.videoSmartZoomMode
            autoZoomOutOnIdle = EditorPreferences.videoAutoZoomOutOnIdle
            blurStyle = EditorPreferences.videoBlurStyle
            blurIntensity = EditorPreferences.videoBlurIntensity
            isKeystrokesEnabled = EditorPreferences.videoKeystrokesEnabled
            keystrokeFilter = EditorPreferences.videoKeystrokeFilter
            keystrokePosition = EditorPreferences.videoKeystrokePosition
            keystrokeSize = EditorPreferences.videoKeystrokeSize
            isTypingHighlightEnabled = EditorPreferences.videoTypingHighlightEnabled
            isClickHighlightsEnabled = EditorPreferences.videoClickHighlightsEnabled
        }
    }

    func currentPersistedState() -> VideoEditorState {
        VideoEditorState(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            playbackRate: playbackRate,
            cropRect: cropRect,
            isSmartZoomEnabled: isSmartZoomEnabled,
            smartZoomScale: smartZoomScale,
            smartZoomMode: smartZoomMode,
            autoZoomOutOnIdle: autoZoomOutOnIdle,
            blurStyle: blurStyle,
            blurIntensity: blurIntensity,
            annotations: annotations.map { SavedVideoAnnotation(from: $0) },
            isKeystrokesEnabled: isKeystrokesEnabled,
            keystrokeFilter: keystrokeFilter,
            keystrokePosition: keystrokePosition,
            keystrokeSize: keystrokeSize,
            isTypingHighlightEnabled: isTypingHighlightEnabled,
            isClickHighlightsEnabled: isClickHighlightsEnabled
        )
    }

    func scheduleStateSave() {
        guard !isRestoringState else { return }
        saveStateTask?.cancel()
        saveStateTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled else { return }
            VideoEditorStateStore.save(self.currentPersistedState(), forVideoURL: self.videoURL)
        }
    }

    func flushStateSave() {
        saveStateTask?.cancel()
        saveStateTask = nil
        VideoEditorStateStore.save(currentPersistedState(), forVideoURL: videoURL)
    }

}
