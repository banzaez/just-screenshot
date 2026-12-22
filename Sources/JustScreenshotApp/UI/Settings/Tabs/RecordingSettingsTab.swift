import SwiftUI

struct RecordingSettingsTab: View {
    @Bindable var settings = AppSettings.shared
    var permissions = PermissionsMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Группа: Видео (FPS и панель управления)
            GlassCard {
                VStack(alignment: .leading, spacing: 16) {
                    GlassSectionHeader(
                        title: L("settings.recording.params"),
                        systemImage: "record.circle.fill",
                        iconColor: .red
                    )

                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("settings.recording.fps"))
                                .font(.system(size: 12, weight: .medium))
                            Text(L("settings.recording.fps_desc"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Picker("", selection: $settings.recordingFrameRate) {
                            ForEach(AppSettings.supportedRecordingFrameRates, id: \.self) { fps in
                                Text("\(fps)").tag(fps)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 250)
                    }

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.recording.show_bar"),
                        subtitle: L("settings.recording.show_bar_desc"),
                        isOn: $settings.showFloatingBarDuringRecording
                    )
                }
            }

            // Группа: Звук и ввод (клавиши, системный звук, микрофон)
            GlassCard {
                VStack(alignment: .leading, spacing: 16) {
                    GlassSectionHeader(
                        title: L("settings.recording.audio_input_header"),
                        systemImage: "waveform",
                        iconColor: .blue
                    )

                    GlassToggleRow(
                        title: L("settings.recording.system_audio"),
                        subtitle: L("settings.recording.system_audio_desc"),
                        isOn: $settings.recordSystemAudio
                    )

                    if #available(macOS 15.0, *) {
                        GlassDivider()

                        GlassToggleRow(
                            title: L("settings.recording.microphone"),
                            subtitle: L("settings.recording.microphone_desc"),
                            isOn: $settings.recordMicrophone
                        )
                    }

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.recording.record_keystrokes"),
                        subtitle: L("settings.recording.record_keystrokes_desc"),
                        isOn: $settings.recordKeystrokes
                    )

                    if !permissions.accessibilityGranted {
                        GlassDivider()

                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.orange)
                                .font(.system(size: 14))

                            Text(L("settings.recording.accessibility_needed"))
                                .font(.system(size: 11))
                                .foregroundColor(.primary)
                                .fixedSize(horizontal: false, vertical: true)

                            Spacer()

                            GlassButton(
                                title: L("settings.recording.accessibility_button"),
                                icon: "lock.shield"
                            ) {
                                permissions.requestAccessibility()
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.orange.opacity(0.12))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.orange.opacity(0.3), lineWidth: 1)
                        )
                    }
                }
            }

            // Сводка формата
            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    GlassSectionHeader(
                        title: L("settings.recording.format_header"),
                        systemImage: "film.stack.fill",
                        iconColor: .indigo
                    )

                    VStack(spacing: 10) {
                        formatRow(
                            title: L("settings.recording.codec_label"),
                            value: (settings.recordSystemAudio || settings.recordMicrophone)
                                ? "\(L("settings.recording.codec_with_audio")) · \(settings.recordingFrameRate) fps"
                                : "Apple H.264 (MP4) · \(settings.recordingFrameRate) fps"
                        )
                        GlassDivider()
                        formatRow(title: L("settings.recording.cursor_label"), value: L("settings.recording.cursor_enabled"))
                        GlassDivider()
                        formatRow(title: L("settings.recording.editor_label"), value: L("settings.recording.editor_open"))
                    }
                }
            }
        }
        .onAppear {
            permissions.refresh()
        }
    }

    private func formatRow(title: String, value: String) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(.primary)
            Spacer()
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                )
        }
    }
}
