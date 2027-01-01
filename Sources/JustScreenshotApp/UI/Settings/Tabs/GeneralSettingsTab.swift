import SwiftUI
import AppKit

struct GeneralSettingsTab: View {
    @Bindable var settings = AppSettings.shared
    var launchAtLogin = LaunchAtLoginManager.shared
    var updater = UpdaterManager.shared
    var permissions = PermissionsMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PermissionsStatusCard()

            // Приложение и система (язык + автозапуск)
            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    GlassSectionHeader(
                        title: L("settings.system.header"),
                        systemImage: "macwindow.badge.plus",
                        iconColor: .teal
                    )

                    HStack(spacing: 12) {
                        Text(L("settings.language.header"))
                            .font(.system(size: 12))
                        Spacer()
                        Picker(L("settings.language.header"), selection: $settings.language) {
                            ForEach(AppLanguage.allCases) { lang in
                                Text("\(lang.flagIcon)  \(lang.localizedName)")
                                    .tag(lang)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .frame(width: 210)
                        .accessibilityLabel(L("settings.language.header"))
                    }

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.launch_at_login"),
                        isOn: Binding(
                            get: { launchAtLogin.isEnabled },
                            set: { launchAtLogin.setLaunchAtLogin($0) }
                        )
                    )
                }
            }

            // Скриншоты, захват и сохранение
            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    GlassSectionHeader(
                        title: L("settings.capture.header"),
                        systemImage: "camera.viewfinder",
                        iconColor: .indigo
                    )

                    GlassToggleRow(
                        title: L("settings.copy_clipboard"),
                        isOn: $settings.copyToClipboardOnCapture
                    )

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.show_hud"),
                        isOn: $settings.showQuickAccessHUD
                    )

                    if settings.showQuickAccessHUD {
                        GlassDivider()

                        HStack {
                            Text(L("settings.hud_timeout"))
                                .font(.system(size: 12))
                            Spacer()
                            Picker("", selection: $settings.hudLifetimeSeconds) {
                                Text(L("unit.seconds_short", 5)).tag(5)
                                Text(L("unit.seconds_short", 9)).tag(9)
                                Text(L("unit.seconds_short", 15)).tag(15)
                                Text(L("settings.hud_timeout_never")).tag(0)
                            }
                            .labelsHidden()
                            .accessibilityLabel(L("settings.hud_timeout"))
                            .pickerStyle(.segmented)
                            .frame(width: 240)
                        }
                    }

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.play_sound"),
                        isOn: $settings.playSound
                    )

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.url_commands"),
                        subtitle: L("settings.url_commands_desc"),
                        isOn: $settings.enableURLSchemeCommands
                    )

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.auto_save"),
                        subtitle: L("settings.auto_save_desc"),
                        isOn: $settings.autoSaveCaptures
                    )

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "folder")
                                .foregroundColor(.secondary)
                                .font(.system(size: 13))
                            Text(
                                settings.defaultSaveDirectoryPath.isEmpty
                                    ? L("settings.save_dir.not_selected")
                                    : settings.defaultSaveDirectoryPath
                            )
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.white.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
                        )

                        HStack(spacing: 8) {
                            GlassButton(title: L("settings.choose"), icon: "folder.badge.gearshape") {
                                selectSaveDirectory()
                            }
                            .fixedSize(horizontal: true, vertical: false)

                            GlassButton(title: L("settings.reveal_dir"), icon: "arrow.up.right.square") {
                                let path = settings.defaultSaveDirectoryPath
                                let url = path.isEmpty
                                    ? FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
                                    : URL(fileURLWithPath: path, isDirectory: true)
                                if let url {
                                    NSWorkspace.shared.open(url)
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)

                            GlassButton(title: L("settings.reset_dir"), icon: "arrow.counterclockwise") {
                                let defaultMovies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first?.path ?? ""
                                settings.defaultSaveDirectoryPath = defaultMovies
                            }
                            .fixedSize(horizontal: true, vertical: false)

                            Spacer()
                        }
                    }
                }
            }

            // История и хранилище (автоочистка по сроку и объёму)
            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    GlassSectionHeader(
                        title: L("settings.history.header"),
                        systemImage: "clock.arrow.circlepath",
                        iconColor: .orange
                    )

                    HStack {
                        Text(L("settings.history.max_age"))
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: $settings.historyMaxAgeDays) {
                            ForEach(AppSettings.supportedHistoryMaxAgeDays, id: \.self) { days in
                                Text(days == 0 ? L("settings.history.unlimited") : L("settings.history.days_short", days))
                                    .tag(days)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel(L("settings.history.max_age"))
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                    }

                    GlassDivider()

                    HStack {
                        Text(L("settings.history.max_size"))
                            .font(.system(size: 12))
                        Spacer()
                        Picker("", selection: $settings.historyMaxStorageGB) {
                            ForEach(AppSettings.supportedHistoryMaxStorageGB, id: \.self) { gb in
                                Text(gb == 0 ? L("settings.history.unlimited") : L("settings.history.gb_short", gb))
                                    .tag(gb)
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel(L("settings.history.max_size"))
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                    }

                    Text(L("settings.history.favorites_protected"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }

            // Запись экрана (только глобальные параметры, которых нет на панели записи)
            GlassCard {
                VStack(alignment: .leading, spacing: 14) {
                    GlassSectionHeader(
                        title: L("settings.recording.params"),
                        systemImage: "record.circle.fill",
                        iconColor: .red
                    )

                    GlassToggleRow(
                        title: L("settings.recording.show_bar"),
                        subtitle: L("settings.recording.show_bar_desc"),
                        isOn: $settings.showFloatingBarDuringRecording
                    )

                    GlassDivider()

                    GlassToggleRow(
                        title: L("settings.recording.record_keystrokes"),
                        subtitle: L("settings.recording.record_keystrokes_desc"),
                        isOn: $settings.recordKeystrokes
                    )

                    if settings.recordKeystrokes && !permissions.accessibilityGranted {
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

            // О программе и обновления Sparkle
            GlassCard {
                HStack(spacing: 14) {
                    GlassIconBadge(
                        systemImage: "sparkles",
                        color: .purple,
                        size: 38,
                        cornerRadius: 11,
                        iconSize: 17
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("Just Screenshot")
                                .font(.system(size: 13.5, weight: .semibold))
                            if let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                                Text("v\(appVersion)")
                                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.white.opacity(0.08)))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
                            }
                        }

                        if let status = updater.lastStatus {
                            Text(status)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(updater.isLastStatusError ? .red : .green)
                        } else {
                            Text(L("updater.subtitle"))
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                    }

                    Spacer()

                    GlassButton(
                        title: updater.isChecking ? L("updater.checking") : L("menu.check_updates"),
                        icon: "arrow.triangle.2.circlepath",
                        isLoading: updater.isChecking
                    ) {
                        updater.checkForUpdates()
                    }
                    .disabled(!updater.canCheckForUpdates || updater.isChecking)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .onAppear {
            launchAtLogin.refreshStatus()
            permissions.refresh()
        }
        .onChange(of: settings.historyMaxAgeDays) { _, _ in
            Task { await HistoryStore.shared.enforceRetentionPolicy() }
        }
        .onChange(of: settings.historyMaxStorageGB) { _, _ in
            Task { await HistoryStore.shared.enforceRetentionPolicy() }
        }
    }

    private func selectSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = L("settings.select_button")
        if !settings.defaultSaveDirectoryPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: settings.defaultSaveDirectoryPath, isDirectory: true)
        } else {
            panel.directoryURL = ImageExporter.defaultSaveDirectoryURL()
        }

        NSApp.activate()
        if panel.runModal() == .OK, let url = panel.url {
            settings.defaultSaveDirectoryPath = url.path
        }
    }
}
