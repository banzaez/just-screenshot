import SwiftUI
import AppKit

/// Плавающая панель управления записью экрана.
/// В режиме подготовки (.isRecordingPreparing) отображает настройки (разрешение/пресеты, нажатия клавиш, клики, затемнение экрана, таймер) и кнопку «Запись».
/// В режиме активной записи (.isRecording) отображает таймер, паузу/возобновление, стоп (Done) и отмену (Trash).
public struct RecordingControlBarView: View {
    var windowManager: AppWindowManager
    var settings: AppSettings = .shared
    
    var onStartRecording: () -> Void
    var onSelectPreset: (CGRect) -> Void
    var onRequestNewArea: () -> Void
    var onToggleDimming: () -> Void
    var onPauseResume: () -> Void
    var onStop: () -> Void
    var onCancel: () -> Void
    var onLayoutChange: () -> Void
    
    public init(
        windowManager: AppWindowManager = .shared,
        onStartRecording: @escaping () -> Void = {},
        onSelectPreset: @escaping (CGRect) -> Void = { _ in },
        onRequestNewArea: @escaping () -> Void = {},
        onToggleDimming: @escaping () -> Void = {},
        onPauseResume: @escaping () -> Void,
        onStop: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onLayoutChange: @escaping () -> Void = {}
    ) {
        self.windowManager = windowManager
        self.onStartRecording = onStartRecording
        self.onSelectPreset = onSelectPreset
        self.onRequestNewArea = onRequestNewArea
        self.onToggleDimming = onToggleDimming
        self.onPauseResume = onPauseResume
        self.onStop = onStop
        self.onCancel = onCancel
        self.onLayoutChange = onLayoutChange
    }
    
    private var formattedTime: String {
        let total = Int(windowManager.recordingDuration)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }
    
    public var body: some View {
        Group {
            if windowManager.isRecording {
                activeRecordingBar
            } else {
                setupControlBar
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(StudioStyle.FloatingPanel(shape: Capsule()))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .preferredColorScheme(.dark)
        .onChange(of: settings.recordingFrameRate) { _, _ in onLayoutChange() }
        .onChange(of: settings.recordingCountdownSeconds) { _, _ in onLayoutChange() }
        .onChange(of: windowManager.recordingRect.size) { _, _ in onLayoutChange() }
        .onChange(of: windowManager.isRecordingPaused) { _, _ in onLayoutChange() }
        .onChange(of: Int(windowManager.recordingDuration) >= 3600) { _, _ in onLayoutChange() }
    }
    
    // MARK: - Панель настройки перед записью (Setup Mode)
    
    private var setupControlBar: some View {
        HStack(spacing: 14) {
            // Выбор разрешения / пресетов
            Menu {
                Button("1920 × 1080 (1080p)") {
                    onSelectPreset(presetRect(width: 1920, height: 1080))
                }
                Button("1280 × 720 (720p)") {
                    onSelectPreset(presetRect(width: 1280, height: 720))
                }
                Button("854 × 480 (480p)") {
                    onSelectPreset(presetRect(width: 854, height: 480))
                }
                Divider()
                Button(L("recording.bar.fullscreen")) {
                    onSelectPreset(fullScreenRect())
                }
                Divider()
                Button(L("recording.bar.select_new_area")) {
                    onRequestNewArea()
                }
            } label: {
                setupMenuLabel(
                    icon: "aspectratio",
                    text: "\(Int(windowManager.recordingRect.width)) × \(Int(windowManager.recordingRect.height))",
                    horizontalPadding: 12
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("recording.bar.presets"))
            .accessibilityLabel(L("recording.bar.presets"))

            // Выбор частоты кадров (FPS)
            Menu {
                ForEach(AppSettings.supportedRecordingFrameRates, id: \.self) { fps in
                    Button {
                        settings.recordingFrameRate = fps
                    } label: {
                        if settings.recordingFrameRate == fps {
                            Label("\(fps) fps", systemImage: "checkmark")
                        } else {
                            Text("\(fps) fps")
                        }
                    }
                }
            } label: {
                setupMenuLabel(
                    icon: nil,
                    text: "\(settings.recordingFrameRate) fps",
                    horizontalPadding: 10
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("settings.recording.fps"))
            .accessibilityLabel(L("settings.recording.fps"))
            
            Divider()
                .frame(height: 20)
                .background(Color.white.opacity(0.2))
            
            // Настройки записи (переключатели)
            HStack(spacing: 9) {
                // Затемнение экрана вокруг области записи
                setupCircleToggle(
                    icon: settings.dimOutsideRecordingArea ? "circle.lefthalf.filled" : "circle",
                    isActive: settings.dimOutsideRecordingArea,
                    helpKey: "recording.bar.dim_help"
                ) {
                    settings.dimOutsideRecordingArea.toggle()
                    onToggleDimming()
                }
                
                // Таймер обратного отсчета (0с или 3с)
                Button(action: {
                    settings.recordingCountdownSeconds = settings.recordingCountdownSeconds > 0 ? 0 : 3
                }) {
                    HStack(spacing: 3) {
                        Image(systemName: "timer")
                            .font(.system(size: 11, weight: .semibold))
                        if settings.recordingCountdownSeconds > 0 {
                            Text(L("unit.seconds_short", settings.recordingCountdownSeconds))
                                .font(.system(size: 11, weight: .bold))
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .foregroundColor(settings.recordingCountdownSeconds > 0 ? .white : .white.opacity(0.45))
                    .padding(.horizontal, settings.recordingCountdownSeconds > 0 ? 8 : 7)
                    .frame(height: 32)
                    .background(settings.recordingCountdownSeconds > 0 ? StudioStyle.accent : Color.white.opacity(0.1))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(L("recording.bar.countdown_help"))
                .accessibilityLabel(L("recording.bar.countdown_help"))

                // Запись системного звука (по умолчанию выкл)
                setupCircleToggle(
                    icon: settings.recordSystemAudio ? "speaker.wave.2.fill" : "speaker.slash",
                    isActive: settings.recordSystemAudio,
                    helpKey: "settings.recording.system_audio"
                ) {
                    settings.recordSystemAudio.toggle()
                }

                // Запись микрофона (macOS 15+, по умолчанию выкл)
                if #available(macOS 15.0, *) {
                    setupCircleToggle(
                        icon: settings.recordMicrophone ? "mic.fill" : "mic.slash",
                        isActive: settings.recordMicrophone,
                        helpKey: "settings.recording.microphone"
                    ) {
                        settings.recordMicrophone.toggle()
                    }
                }
            }
            .fixedSize()
            
            Divider()
                .frame(height: 20)
                .background(Color.white.opacity(0.2))
            
            // Кнопка запуска записи
            Button(action: onStartRecording) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 8, height: 8)
                    Text(L("recording.bar.start_record"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: "return")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.7))
                }
                .padding(.horizontal, 16)
                .frame(height: 32)
                .background(StudioStyle.recording)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L("recording.bar.start_help"))
            .accessibilityLabel(L("recording.bar.start_help"))
            
            // Кнопка закрытия / отмены
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white.opacity(0.75))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L("alert.cancel"))
            .accessibilityLabel(L("alert.cancel"))
        }
    }
    
    // MARK: - Helpers

    private func setupMenuLabel(icon: String?, text: String, horizontalPadding: CGFloat) -> some View {
        HStack(spacing: icon == nil ? 4 : 6) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
            }
            Text(text)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .lineLimit(1)
                .fixedSize()
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .bold))
        }
        .foregroundColor(.white)
        .padding(.horizontal, horizontalPadding)
        .frame(height: 32)
        .background(Color.white.opacity(0.12))
        .cornerRadius(7)
    }

    private func setupCircleToggle(
        icon: String,
        isActive: Bool,
        helpKey: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isActive ? .white : .white.opacity(0.45))
                .frame(width: 32, height: 32)
                .background(isActive ? StudioStyle.accent : Color.white.opacity(0.1))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(L(helpKey))
        .accessibilityLabel(L(helpKey))
    }

    // MARK: - Панель во время записи (Active Recording Mode)
    
    private var activeRecordingBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Circle()
                    .fill(windowManager.isRecordingPaused ? Color.orange : Color.red)
                    .frame(width: 10, height: 10)
                    .overlay(
                        Circle()
                            .stroke(windowManager.isRecordingPaused ? Color.orange.opacity(0.2) : Color.red.opacity(0.2), lineWidth: 4)
                            .padding(-2)
                    )
                    .accessibilityHidden(true)
                
                Text(formattedTime)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel(L("recording.bar.timer_a11y", formattedTime))
                
                if windowManager.isRecordingPaused {
                    Text(L("recording.bar.pause_badge"))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.2))
                        .cornerRadius(4)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .padding(.leading, 4)
            .accessibilityElement(children: .combine)
            .fixedSize()
            
            Divider()
                .frame(height: 20)
                .background(Color.white.opacity(0.2))
                .accessibilityHidden(true)
            
            Button(action: onPauseResume) {
                Image(systemName: windowManager.isRecordingPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(0.12))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(windowManager.isRecordingPaused ? L("recording.bar.resume_help") : L("recording.bar.pause_help"))
            .accessibilityLabel(windowManager.isRecordingPaused ? L("recording.bar.resume_help") : L("recording.bar.pause_help"))
            
            Button(action: onStop) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.white)
                        .frame(width: 9, height: 9)
                    Text(L("recording.bar.done"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(StudioStyle.recording)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L("recording.bar.done_help"))
            .accessibilityLabel(L("recording.bar.done_help"))
            
            Button(action: onCancel) {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.7))
                    .frame(width: 30, height: 30)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L("recording.bar.cancel_help"))
            .accessibilityLabel(L("recording.bar.cancel_help"))
        }
    }
    
    // MARK: - Helpers для расчета прямоугольников пресетов
    
    private func presetRect(width pixelWidth: CGFloat, height pixelHeight: CGFloat) -> CGRect {
        guard let targetScreen = ScreenCoordinateSpace.targetScreen(for: windowManager.recordingRect) else {
            return windowManager.recordingRect
        }
        let scale = max(1.0, targetScreen.backingScaleFactor)
        let logicalWidth = (pixelWidth / scale).rounded()
        let logicalHeight = (pixelHeight / scale).rounded()
        let screenFrame = targetScreen.frame
        let w = min(logicalWidth, screenFrame.width)
        let h = min(logicalHeight, screenFrame.height)
        let center = CGPoint(x: windowManager.recordingRect.midX, y: windowManager.recordingRect.midY)
        var x = center.x - w / 2
        var y = center.y - h / 2
        
        x = max(screenFrame.minX, min(screenFrame.maxX - w, x))
        y = max(screenFrame.minY, min(screenFrame.maxY - h, y))
        return CGRect(x: x, y: y, width: w, height: h)
    }
    
    private func fullScreenRect() -> CGRect {
        guard let targetScreen = ScreenCoordinateSpace.targetScreen(for: windowManager.recordingRect) else {
            return windowManager.recordingRect
        }
        return targetScreen.frame
    }
}
