import Foundation
import ScreenCaptureKit
import AVFoundation
import CoreGraphics
import Cocoa

public enum ScreenRecorderError: LocalizedError, Sendable {
    case recordingAlreadyStarting
    case displayNotFound
    case failedToAddVideoInput
    case failedToStartWriting
    case zeroFramesCaptured
    case finalizeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .recordingAlreadyStarting:
            return "Screen recording is already starting."
        case .displayNotFound:
            return "Display not found."
        case .failedToAddVideoInput:
            return "Failed to attach video writer input."
        case .failedToStartWriting:
            return "Failed to start AVAssetWriter."
        case .zeroFramesCaptured:
            return "No video frames were captured."
        case .finalizeFailed(let message):
            return message
        }
    }
}

/// Сервис записи выбранной области экрана через ScreenCaptureKit Stream + AVAssetWriter
public final class ScreenRecorderService: NSObject, @unchecked Sendable, SCStreamOutput, SCStreamDelegate {
    public static let shared = ScreenRecorderService()

    private let recordingQueue = DispatchQueue(label: "com.justscreenshot.recorder.queue")

    private var stream: SCStream?
    private var assetWriter: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var microphoneInput: AVAssetWriterInput?
    private var pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?

    private var writerObservation: NSKeyValueObservation?
    private var isStarting = false
    private var startCancelled = false
    private var isRecording = false
    private var isPaused = false
    private var outputURL: URL?
    private var recordingStartTime: CMTime?
    private var pauseStartTime: CMTime?
    private var lastAppendedPTS: CMTime?
    private var lastVideoBuffer: CVPixelBuffer?
    private var lastAppendedAudioPTS: CMTime?
    private var lastAppendedMicPTS: CMTime?
    private var expectedAudioFormat: (sampleRate: Double, channels: UInt32)?
    private var expectedMicFormat: (sampleRate: Double, channels: UInt32)?
    private var appendedFrameCount = 0
    private var totalPausedDuration: CMTime = .zero
    private let unexpectedStopLock = NSLock()
    private var _onUnexpectedStop: (@Sendable (Error, URL?) -> Void)?
    private var _onFirstVideoFrame: (@Sendable (TimeInterval) -> Void)?

    public var onUnexpectedStop: (@Sendable (Error, URL?) -> Void)? {
        get { unexpectedStopLock.withLock { _onUnexpectedStop } }
        set { unexpectedStopLock.withLock { _onUnexpectedStop = newValue } }
    }

    public var onFirstVideoFrame: (@Sendable (TimeInterval) -> Void)? {
        get { unexpectedStopLock.withLock { _onFirstVideoFrame } }
        set { unexpectedStopLock.withLock { _onFirstVideoFrame = newValue } }
    }

    public override init() {
        super.init()
    }

    /// Запуск записи выбранной области экрана (с опциональной записью системного звука и микрофона)
    public func startRecording(
        rect: CGRect,
        destinationURL: URL,
        capturesAudio: Bool = false,
        captureMicrophone: Bool = false,
        frameRate: Int = 60
    ) async throws {
        try recordingQueue.sync {
            guard !isStarting, !isRecording else {
                throw ScreenRecorderError.recordingAlreadyStarting
            }
            isStarting = true
        }

        var didHandOffToStream = false
        defer {
            if !didHandOffToStream {
                recordingQueue.sync {
                    self.isStarting = false
                }
            }
        }

        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let display = ScreenCaptureService.matchingDisplay(in: content, for: rect) else {
            throw ScreenRecorderError.displayNotFound
        }

        let currentPID = ProcessInfo.processInfo.processIdentifier
        let excludedWindows = content.windows.filter {
            JustScreenshotWindowTitles.shouldExcludeFromCapture($0, currentPID: currentPID)
        }
        let filter = SCContentFilter(display: display, excludingWindows: excludedWindows)

        // Преобразуем глобальные координаты в локальные координаты выбранного монитора и ограничиваем его границами
        let rawLocalRect = CGRect(
            x: rect.origin.x - CGFloat(display.frame.origin.x),
            y: rect.origin.y - CGFloat(display.frame.origin.y),
            width: rect.width,
            height: rect.height
        )
        let displayBounds = CGRect(origin: .zero, size: display.frame.size)
        let clamped = rawLocalRect.intersection(displayBounds)
        let localRect = (!clamped.isNull && clamped.width >= 2 && clamped.height >= 2) ? clamped : displayBounds

        let scale = ScreenCaptureService.displayScale(for: display, fallback: 2.0)
        let config = SCStreamConfiguration()
        config.sourceRect = localRect
        let targetWidth = max(2, Int(round(localRect.width * scale)))
        let targetHeight = max(2, Int(round(localRect.height * scale)))
        // Размеры должны быть четными и >= 2 для H.264
        config.width = targetWidth % 2 == 0 ? targetWidth : targetWidth + 1
        config.height = targetHeight % 2 == 0 ? targetHeight : targetHeight + 1
        let clampedFPS = max(5, min(60, frameRate))
        config.minimumFrameInterval = CMTime(value: 1, timescale: Int32(clampedFPS))
        config.showsCursor = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.capturesAudio = capturesAudio
        var micEnabled = false
        if #available(macOS 15.0, *), captureMicrophone {
            config.captureMicrophone = true
            micEnabled = true
        }
        if capturesAudio || micEnabled {
            config.sampleRate = 48_000
            config.channelCount = 2
        }

        // Настройка AVAssetWriter
        if FileManager.default.fileExists(atPath: destinationURL.path) {
            throw CocoaError(.fileWriteFileExists)
        }

        let writer = try AVAssetWriter(outputURL: destinationURL, fileType: .mp4)
        let pixelCount = config.width * config.height
        let averageBitRate = min(40_000_000, max(4_000_000, pixelCount * 6))
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: config.width,
            AVVideoHeightKey: config.height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: averageBitRate,
                AVVideoExpectedSourceFrameRateKey: clampedFPS
            ]
        ]

        let input = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        input.expectsMediaDataInRealTime = true

        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
                kCVPixelBufferWidthKey as String: config.width,
                kCVPixelBufferHeightKey as String: config.height
            ]
        )

        guard writer.canAdd(input) else {
            throw ScreenRecorderError.failedToAddVideoInput
        }
        writer.add(input)

        let aacSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000
        ]

        var systemAudioWriterInput: AVAssetWriterInput?
        if capturesAudio {
            let sysInput = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            sysInput.expectsMediaDataInRealTime = true
            if writer.canAdd(sysInput) {
                writer.add(sysInput)
                systemAudioWriterInput = sysInput
            }
        }

        var micWriterInput: AVAssetWriterInput?
        if micEnabled {
            let micInput = AVAssetWriterInput(mediaType: .audio, outputSettings: aacSettings)
            micInput.expectsMediaDataInRealTime = true
            if writer.canAdd(micInput) {
                writer.add(micInput)
                micWriterInput = micInput
            }
        }

        guard writer.startWriting() else {
            throw writer.error ?? ScreenRecorderError.failedToStartWriting
        }

        let scStream = SCStream(filter: filter, configuration: config, delegate: self)

        recordingQueue.sync {
            self.outputURL = destinationURL
            self.assetWriter = writer
            self.videoInput = input
            self.audioInput = systemAudioWriterInput
            self.microphoneInput = micWriterInput
            self.pixelBufferAdaptor = adaptor
            self.recordingStartTime = nil
            self.pauseStartTime = nil
            self.lastAppendedPTS = nil
            self.lastVideoBuffer = nil
            self.lastAppendedAudioPTS = nil
            self.lastAppendedMicPTS = nil
            self.expectedAudioFormat = nil
            self.expectedMicFormat = nil
            self.appendedFrameCount = 0
            self.totalPausedDuration = .zero
            self.startCancelled = false
            self.isPaused = false
            self.isRecording = false
            self.isStarting = true
            self.stream = scStream
            self.writerObservation = Self.observeFailure(of: writer) { [weak self] id in
                guard let self else { return }
                self.recordingQueue.async {
                    guard let current = self.assetWriter, ObjectIdentifier(current) == id else { return }
                    self.handleWriterFailure(current)
                }
            }
        }
        didHandOffToStream = true

        // Запуск потока ScreenCaptureKit с отказоустойчивым откатом при ошибке или отмене
        do {
            try scStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: recordingQueue)
            if systemAudioWriterInput != nil {
                try scStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: recordingQueue)
            }
            if #available(macOS 15.0, *), micWriterInput != nil {
                try scStream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: recordingQueue)
            }
            try await scStream.startCapture()
        } catch {
            await cancelPendingStart(expectedStream: scStream)
            throw error
        }

        let wasCancelled: Bool = recordingQueue.sync {
            guard self.stream === scStream, !self.startCancelled else {
                return true
            }
            self.isStarting = false
            self.isRecording = true
            return false
        }
        if wasCancelled {
            try? await scStream.stopCapture()
            await cancelPendingStart(expectedStream: scStream)
            throw CancellationError()
        }
    }

    private func cancelPendingStart(expectedStream: SCStream) async {
        let pendingSession: RecordingSession? = recordingQueue.sync {
            guard self.stream === expectedStream else { return nil }
            let session = self.takeSession()?.1
            self.isStarting = false
            self.startCancelled = false
            return session
        }
        pendingSession?.cancel()
    }

    /// Приостановка записи
    public func pauseRecording() {
        recordingQueue.async {
            guard self.isRecording, !self.isPaused else { return }
            self.isPaused = true
            self.pauseStartTime = CMClockGetTime(CMClockGetHostTimeClock())
        }
    }

    /// Возобновление записи
    public func resumeRecording() {
        recordingQueue.async {
            guard self.isRecording, self.isPaused else { return }
            if let pauseStart = self.pauseStartTime {
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                let delta = CMTimeSubtract(now, pauseStart)
                if CMTimeCompare(delta, .zero) > 0 {
                    self.totalPausedDuration = CMTimeAdd(self.totalPausedDuration, delta)
                }
                self.pauseStartTime = nil
            }
            self.isPaused = false
        }
    }

    // После передачи с recordingQueue только владелец сессии может завершить запись.
    struct RecordingSession: @unchecked Sendable {
        let writer: AVAssetWriter
        let url: URL
        let frameCount: Int
        let lastVideoPTS: CMTime?
        let lastVideoBuffer: CVPixelBuffer?
        let videoInput: AVAssetWriterInput?
        let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor?
        let endPTS: CMTime

        init(
            writer: AVAssetWriter,
            url: URL,
            frameCount: Int,
            lastVideoPTS: CMTime? = nil,
            lastVideoBuffer: CVPixelBuffer? = nil,
            videoInput: AVAssetWriterInput? = nil,
            pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor? = nil,
            endPTS: CMTime = .invalid
        ) {
            self.writer = writer
            self.url = url
            self.frameCount = frameCount
            self.lastVideoPTS = lastVideoPTS
            self.lastVideoBuffer = lastVideoBuffer
            self.videoInput = videoInput
            self.pixelBufferAdaptor = pixelBufferAdaptor
            self.endPTS = endPTS
        }

        func finish(stoppingCapture: () async throws -> Void) async throws -> URL {
            do {
                try await stoppingCapture()
            } catch {
                // Ошибка остановки SCStream не мешает закрыть уже записанные кадры.
                AppLogger.recording.error("Failed to stop capture: \(error.localizedDescription, privacy: .public)")
            }
            guard writer.status == .writing else {
                try? FileManager.default.removeItem(at: url)
                throw writer.error ?? ScreenRecorderError.finalizeFailed("Recording writer stopped")
            }
            guard frameCount > 0 else {
                cancel()
                throw ScreenRecorderError.zeroFramesCaptured
            }

            if let lastPTS = lastVideoPTS {
                let effectiveEndPTS: CMTime
                if endPTS.isValid, CMTimeCompare(endPTS, lastPTS) > 0 {
                    effectiveEndPTS = endPTS
                } else {
                    effectiveEndPTS = CMTimeAdd(lastPTS, CMTime(value: 1, timescale: 30))
                }
                if frameCount == 1,
                   let buffer = lastVideoBuffer,
                   let adaptor = pixelBufferAdaptor,
                   let input = videoInput,
                   input.isReadyForMoreMediaData {
                    adaptor.append(buffer, withPresentationTime: effectiveEndPTS)
                }
                writer.endSession(atSourceTime: effectiveEndPTS)
            }

            for input in writer.inputs { input.markAsFinished() }
            await writer.finishWriting()
            guard writer.status == .completed else {
                try? FileManager.default.removeItem(at: url)
                throw writer.error ?? ScreenRecorderError.finalizeFailed("Recording finalize failed")
            }
            return url
        }

        func cancel() {
            if writer.status == .writing { writer.cancelWriting() }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func currentEndPTS() -> CMTime {
        let referenceTime = (isPaused ? pauseStartTime : nil) ?? CMClockGetTime(CMClockGetHostTimeClock())
        return CMTimeSubtract(referenceTime, totalPausedDuration)
    }

    private func takeSession() -> (SCStream, RecordingSession)? {
        dispatchPrecondition(condition: .onQueue(recordingQueue))
        guard let stream, let assetWriter, let outputURL else { return nil }
        let session = RecordingSession(
            writer: assetWriter,
            url: outputURL,
            frameCount: appendedFrameCount,
            lastVideoPTS: lastAppendedPTS,
            lastVideoBuffer: lastVideoBuffer,
            videoInput: videoInput,
            pixelBufferAdaptor: pixelBufferAdaptor,
            endPTS: currentEndPTS()
        )
        writerObservation = nil
        onFirstVideoFrame = nil
        self.stream = nil
        self.assetWriter = nil
        self.outputURL = nil
        videoInput = nil
        audioInput = nil
        microphoneInput = nil
        pixelBufferAdaptor = nil
        lastVideoBuffer = nil
        expectedAudioFormat = nil
        expectedMicFormat = nil
        isStarting = false
        startCancelled = false
        isRecording = false
        isPaused = false
        return (stream, session)
    }

    public func stopRecording() async throws -> URL? {
        guard let (stream, session) = recordingQueue.sync(execute: takeSession) else { return nil }
        return try await session.finish { try await stream.stopCapture() }
    }

    public func cancelRecording() async {
        let result: (SCStream, RecordingSession)? = recordingQueue.sync {
            if isStarting && !isRecording {
                // Помечаем отмену, чтобы startRecording сам остановил SCStream после startCapture()
                startCancelled = true
                return nil
            }
            return takeSession()
        }
        guard let (stream, session) = result else { return }
        try? await stream.stopCapture()
        session.cancel()
    }

    static func observeFailure(
        of writer: AVAssetWriter,
        notify: @escaping @Sendable (ObjectIdentifier) -> Void
    ) -> NSKeyValueObservation {
        writer.observe(\.status, options: [.initial, .new]) { writer, _ in
            if writer.status == .failed { notify(ObjectIdentifier(writer)) }
        }
    }

    private func handleWriterFailure(_ writer: AVAssetWriter) {
        guard writer.status == .failed else { return }
        let error = writer.error ?? ScreenRecorderError.finalizeFailed("Recording writer failed")
        guard let (stream, session) = takeSession() else { return }
        nonisolated(unsafe) let failedStream = stream
        Task {
            try? await failedStream.stopCapture()
            session.cancel()
        }
        onUnexpectedStop?(error, nil)
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        nonisolated(unsafe) let stoppedStream = stream
        recordingQueue.async {
            guard self.stream === stoppedStream, let (_, session) = self.takeSession() else { return }
            let handler = self.onUnexpectedStop
            Task {
                let savedURL = try? await session.finish {}
                handler?(error, savedURL)
            }
        }
    }

    // MARK: - SCStreamOutput

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard self.stream === stream, isRecording, !isPaused, let writer = assetWriter else { return }
        guard writer.status == .writing else {
            handleWriterFailure(writer)
            return
        }
        defer { handleWriterFailure(writer) }

        switch type {
        case .screen:
            handleScreenSampleBuffer(sampleBuffer, writer: writer)
        case .audio:
            appendAudioSampleBuffer(sampleBuffer, isMicrophone: false, writer: writer)
        case .microphone:
            if #available(macOS 15.0, *) {
                appendAudioSampleBuffer(sampleBuffer, isMicrophone: true, writer: writer)
            }
        @unknown default:
            break
        }
    }

    private func handleScreenSampleBuffer(_ sampleBuffer: CMSampleBuffer, writer: AVAssetWriter) {
        // Игнорируем неполные/пустые системные буферы (idle / suspended / blank)
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[String: Any]],
           let statusRaw = attachments.first?[SCStreamFrameInfo.status.rawValue] as? Int,
           let status = SCFrameStatus(rawValue: statusRaw),
           status != .complete {
            return
        }

        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let adjustedPts = CMTimeSubtract(pts, totalPausedDuration)

        if let lastPTS = lastAppendedPTS, CMTimeCompare(adjustedPts, lastPTS) <= 0 {
            return
        }

        if recordingStartTime == nil {
            recordingStartTime = adjustedPts
            writer.startSession(atSourceTime: adjustedPts)
            let uptime = ProcessInfo.processInfo.systemUptime
            onFirstVideoFrame?(uptime)
        }

        if let input = videoInput, input.isReadyForMoreMediaData, let adaptor = pixelBufferAdaptor {
            if adaptor.append(imageBuffer, withPresentationTime: adjustedPts) {
                lastAppendedPTS = adjustedPts
                lastVideoBuffer = imageBuffer
                appendedFrameCount += 1
            } else if let err = writer.error {
                AppLogger.recording.error("ScreenRecorderService frame append error: \(err.localizedDescription, privacy: .public)")
            }
        }
    }

    private func appendAudioSampleBuffer(
        _ sampleBuffer: CMSampleBuffer,
        isMicrophone: Bool,
        writer: AVAssetWriter
    ) {
        guard let input = isMicrophone ? microphoneInput : audioInput,
              let startTime = recordingStartTime,
              input.isReadyForMoreMediaData else { return }
        guard CMSampleBufferDataIsReady(sampleBuffer) else { return }

        guard let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(formatDesc)?.pointee,
              asbd.mSampleRate > 0,
              asbd.mChannelsPerFrame > 0 else {
            return
        }

        let currentFormat = (sampleRate: asbd.mSampleRate, channels: asbd.mChannelsPerFrame)
        if isMicrophone {
            if let expected = expectedMicFormat {
                if expected.sampleRate != currentFormat.sampleRate || expected.channels != currentFormat.channels {
                    AppLogger.recording.warning("Dropping microphone buffer after format change: \(currentFormat.sampleRate, privacy: .public)Hz/\(currentFormat.channels, privacy: .public)ch")
                    return
                }
            } else {
                expectedMicFormat = currentFormat
            }
        } else {
            if let expected = expectedAudioFormat {
                if expected.sampleRate != currentFormat.sampleRate || expected.channels != currentFormat.channels {
                    AppLogger.recording.warning("Dropping system audio buffer after format change: \(currentFormat.sampleRate, privacy: .public)Hz/\(currentFormat.channels, privacy: .public)ch")
                    return
                }
            } else {
                expectedAudioFormat = currentFormat
            }
        }

        let adjustedBuffer: CMSampleBuffer
        if CMTimeCompare(totalPausedDuration, .zero) == 0 {
            adjustedBuffer = sampleBuffer
        } else if let shifted = shiftSampleBufferTiming(sampleBuffer, by: CMTimeMultiply(totalPausedDuration, multiplier: -1)) {
            adjustedBuffer = shifted
        } else {
            return
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(adjustedBuffer)
        guard CMTimeCompare(pts, startTime) >= 0 else { return }
        let prevPTS = isMicrophone ? lastAppendedMicPTS : lastAppendedAudioPTS
        if let prev = prevPTS, CMTimeCompare(pts, prev) <= 0 {
            return
        }

        if input.append(adjustedBuffer) {
            if isMicrophone {
                lastAppendedMicPTS = pts
            } else {
                lastAppendedAudioPTS = pts
            }
        } else {
            if let err = writer.error {
                AppLogger.recording.error("ScreenRecorderService audio append error: \(err.localizedDescription, privacy: .public)")
            }
            if isMicrophone {
                microphoneInput = nil
            } else {
                audioInput = nil
            }
        }
    }

    private func shiftSampleBufferTiming(_ sampleBuffer: CMSampleBuffer, by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count) == noErr,
              count > 0 else {
            return nil
        }
        var timingInfo = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        guard CMSampleBufferGetSampleTimingInfoArray(sampleBuffer, entryCount: count, arrayToFill: &timingInfo, entriesNeededOut: &count) == noErr else {
            return nil
        }
        for i in 0..<count {
            if timingInfo[i].decodeTimeStamp.isValid {
                timingInfo[i].decodeTimeStamp = CMTimeAdd(timingInfo[i].decodeTimeStamp, offset)
            }
            if timingInfo[i].presentationTimeStamp.isValid {
                timingInfo[i].presentationTimeStamp = CMTimeAdd(timingInfo[i].presentationTimeStamp, offset)
            }
        }
        var shifted: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: sampleBuffer,
            sampleTimingEntryCount: count,
            sampleTimingArray: &timingInfo,
            sampleBufferOut: &shifted
        )
        return status == noErr ? shifted : nil
    }
}
