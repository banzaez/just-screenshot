import SwiftUI

struct HotkeysSettingsTab: View {
    private let settings = AppSettings.shared
    @State private var recording = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GlassCard(padding: 20) {
                VStack(spacing: 16) {
                    Label(L("palette.title"), systemImage: "camera.viewfinder")
                        .font(.title3.weight(.semibold))
                    if recording {
                        Text(L("settings.hotkeys.press_keys"))
                            .foregroundStyle(StudioStyle.highlight)
                            .frame(height: 46)
                            .background(ShortcutRecorderView(shortcut: Binding(
                                get: { settings.captureShortcut }, set: assign
                            ), onEndRecording: { recording = false }))
                    } else {
                        Button { recording = true } label: {
                            HStack(spacing: 6) {
                                ForEach(Array(settings.captureShortcut.keySymbols.enumerated()), id: \.offset) { _, key in
                                    Text(key)
                                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                                        .frame(minWidth: 42, minHeight: 42)
                                        .background(StudioStyle.selection, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                            .foregroundStyle(StudioStyle.highlight)
                            .frame(height: 46)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(settings.captureShortcut.displayString)
                        .help(L("settings.hotkeys.click_to_change"))
                    }
                    Button(recording ? L("alert.cancel") : L("settings.hotkeys.click_to_change")) {
                        recording.toggle()
                    }
                    .buttonStyle(.link)
                    Divider()
                    Text(L("palette.intro"))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button(L("palette.reset")) { assign(AppSettings.defaultCaptureShortcut) }
                            .disabled(recording || settings.captureShortcut == AppSettings.defaultCaptureShortcut)
                        Spacer()
                        Button(L("palette.try")) { AppWindowManager.shared.toggleCapturePalette() }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioStyle.accent)
                            .disabled(recording)
                    }
                }
            }
            if AppSettings.isSystemScreenshotShortcut(settings.captureShortcut) {
                Label(L("settings.hotkeys.macos_conflict_note"), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(StudioStyle.warning)
            }
            Label(L("settings.hotkeys.protected_note"), systemImage: "shield")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .onDisappear { recording = false }
    }

    private func assign(_ shortcut: ShortcutKey) {
        settings.captureShortcut = shortcut
        AppWindowManager.shared.reloadGlobalHotkeys()
    }
}
