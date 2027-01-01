import SwiftUI
import AVKit
import Combine
import Observation

extension VideoEditorModel {
    func setupPlayerObserver() {
        let interval = CMTime(value: 1, timescale: 30)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                let sec = time.seconds
                guard sec.isFinite else { return }
                if abs(self.currentTime - sec) > 0.002 {
                    self.currentTime = sec
                    self.updateCameraState()
                }
                // Зацикливание внутри диапазона trimStart...trimEnd только во время воспроизведения
                if self.isPlaying && !self.isScrubbing && !self.isLoopSeeking && sec >= self.trimEnd {
                    self.isLoopSeeking = true
                    let target = CMTime(seconds: self.trimStart, preferredTimescale: 600)
                    self.player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
                        Task { @MainActor [weak self] in
                            guard let self else { return }
                            self.isLoopSeeking = false
                            if self.isPlaying {
                                self.player.play()
                                self.player.rate = self.playbackRate
                            }
                        }
                    }
                }
            }
        }

        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: player.currentItem)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.seek(to: self.trimStart, exact: true)
                if self.isPlaying {
                    self.player.play()
                    self.player.rate = self.playbackRate
                }
            }
            .store(in: &cancellables)
    }

    func loadVideoMetadata() {
        metadataTask?.cancel()
        metadataTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let asset = AVURLAsset(url: self.videoURL)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let size = try? await track.load(.naturalSize) {
                let transform = (try? await track.load(.preferredTransform)) ?? .identity
                guard !Task.isCancelled else { return }
                self.naturalSize = VideoAnnotationBurnIn.displaySize(
                    naturalSize: size,
                    preferredTransform: transform
                )
            }
            if let dur = try? await asset.load(.duration).seconds, dur.isFinite, dur > 0 {
                guard !Task.isCancelled else { return }
                self.duration = dur
                if !self.hasUserEditedTrim {
                    let wasRestoring = self.isRestoringState
                    self.isRestoringState = true
                    self.trimEnd = dur
                    self.isRestoringState = wasRestoring
                } else {
                    let wasRestoring = self.isRestoringState
                    self.isRestoringState = true
                    self.trimStart = min(max(0, self.trimStart), max(0, dur - 0.1))
                    self.trimEnd = min(dur, max(self.trimStart + 0.1, self.trimEnd))
                    self.isRestoringState = wasRestoring
                }
                await self.generateThumbnails(count: 10)
            }
        }
    }

    private func generateThumbnails(count: Int) async {
        let duration = self.duration
        let url = self.videoURL
        let thumbs: [NSImage] = await Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return [] }
            let asset = AVURLAsset(url: url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 160, height: 100)
            generator.requestedTimeToleranceBefore = CMTime(seconds: 0.1, preferredTimescale: 600)
            generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)

            var times: [CMTime] = []
            for i in 0..<count {
                times.append(CMTime(seconds: (duration / Double(count)) * Double(i), preferredTimescale: 600))
            }

            var result: [NSImage] = []
            result.reserveCapacity(count)
            do {
                for try await imageResult in generator.images(for: times) {
                    if Task.isCancelled { break }
                    let cgImage = try imageResult.image
                    result.append(NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)))
                }
            } catch {
                // Частичный filmstrip допустим
            }
            return result
        }.value

        guard !Task.isCancelled else { return }
        self.thumbnails = thumbs
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func play() {
        if currentTime < trimStart || currentTime >= trimEnd {
            seek(to: trimStart, exact: true)
        }
        player.play()
        player.rate = playbackRate
        isPlaying = true
    }

    public func pause() {
        player.pause()
        isPlaying = false
    }

    public func seek(to time: Double, exact: Bool = true) {
        let clamped = max(0, min(duration, time))
        currentTime = clamped
        updateCameraState()
        player.currentItem?.cancelPendingSeeks()
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        let tolerance = exact ? CMTime.zero : CMTime(seconds: 0.03, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: tolerance, toleranceAfter: tolerance)
    }

    public func setRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying {
            player.rate = rate
        }
    }

    // Размытие конфиденциальных данных (Blur / Redact)
    public var hasBlurAnnotations: Bool {
        annotations.contains(where: { $0.type == .blur })
    }

    public func pushUndoSnapshot() {
        let snap = EditSnapshot(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            cropRect: cropRect,
            annotations: annotations
        )
        if undoStack.last == snap { return }
        undoStack.append(snap)
        if undoStack.count > 40 {
            undoStack.removeFirst()
        }
        redoStack.removeAll()
        canUndo = !undoStack.isEmpty
        canRedo = false
    }

    public func undo() {
        guard let prev = undoStack.popLast() else { return }
        let current = EditSnapshot(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            cropRect: cropRect,
            annotations: annotations
        )
        redoStack.append(current)
        applySnapshot(prev)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    public func redo() {
        guard let next = redoStack.popLast() else { return }
        let current = EditSnapshot(
            trimStart: trimStart,
            trimEnd: trimEnd,
            hasUserEditedTrim: hasUserEditedTrim,
            cropRect: cropRect,
            annotations: annotations
        )
        undoStack.append(current)
        applySnapshot(next)
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func applySnapshot(_ snap: EditSnapshot) {
        isRestoringState = true
        trimStart = snap.trimStart
        trimEnd = snap.trimEnd
        hasUserEditedTrim = snap.hasUserEditedTrim
        cropRect = snap.cropRect
        annotations = snap.annotations
        isRestoringState = false
        scheduleStateSave()
    }

    public func setTrimInAtPlayhead() {
        pushUndoSnapshot()
        hasUserEditedTrim = true
        trimStart = max(0, min(currentTime, trimEnd - 0.2))
    }

    public func setTrimOutAtPlayhead() {
        pushUndoSnapshot()
        hasUserEditedTrim = true
        trimEnd = min(duration, max(currentTime, trimStart + 0.2))
    }

    public func resetTrim() {
        pushUndoSnapshot()
        hasUserEditedTrim = false
        trimStart = 0
        trimEnd = duration
    }

    public func addAnnotation(type: VideoAnnotationType = .blur) {
        pushUndoSnapshot()
        let offset = CGFloat(annotations.count % 5) * 0.035
        let rect = CGRect(
            x: min(0.65, 0.30 + offset),
            y: min(0.65, 0.30 + offset),
            width: 0.25,
            height: 0.16
        )
        let newItem = VideoAnnotationItem(type: .blur, rect: rect)
        annotations.append(newItem)
        selectedAnnotationID = newItem.id
    }

    public func beginEditGesture() {
        pushUndoSnapshot()
    }

    public func updateAnnotation(_ item: VideoAnnotationItem) {
        if let idx = annotations.firstIndex(where: { $0.id == item.id }) {
            annotations[idx] = item
        }
    }

    public func removeAnnotation(id: UUID) {
        pushUndoSnapshot()
        if selectedAnnotationID == id {
            selectedAnnotationID = nil
        }
        annotations.removeAll { $0.id == id }
    }
}
