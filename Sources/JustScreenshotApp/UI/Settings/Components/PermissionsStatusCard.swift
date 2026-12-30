import SwiftUI

/// Наглядная карточка статусов системных разрешений macOS в стиле Liquid Glass
struct PermissionsStatusCard: View {
    var permissions = PermissionsMonitor.shared
    @State private var isExpanded = false

    private var shouldShowDetails: Bool {
        !permissions.allGranted || isExpanded
    }

    var body: some View {
        GlassCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    GlassSectionHeader(
                        title: L("permissions.header"),
                        subtitle: shouldShowDetails ? L("permissions.subtitle") : nil,
                        systemImage: headerIcon,
                        iconColor: headerColor
                    )

                    summaryBadge

                    if permissions.allGranted {
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    guard permissions.allGranted else { return }
                    withAnimation(.easeInOut(duration: 0.18)) {
                        isExpanded.toggle()
                    }
                }

                if shouldShowDetails {
                    GlassDivider()

                    permissionRow(
                        icon: "display",
                        iconColor: permissions.screenRecordingGranted ? StudioStyle.success : StudioStyle.warning,
                        title: L("permissions.screen_recording.title"),
                        description: L("permissions.screen_recording.desc"),
                        isGranted: permissions.screenRecordingGranted,
                        isRequired: true,
                        actionTitle: L("permissions.grant"),
                        actionIcon: "lock.open",
                        onGrant: { permissions.requestScreenRecording() }
                    )

                    if !permissions.screenRecordingGranted {
                        relaunchBanner
                    }

                    GlassDivider()

                    permissionRow(
                        icon: "keyboard",
                        iconColor: permissions.accessibilityGranted ? StudioStyle.success : .secondary,
                        title: L("permissions.accessibility.title"),
                        description: L("permissions.accessibility.desc"),
                        isGranted: permissions.accessibilityGranted,
                        isRequired: false,
                        actionTitle: L("permissions.grant"),
                        actionIcon: "hand.raised",
                        onGrant: { permissions.requestAccessibility() }
                    )

                    if #available(macOS 15.0, *) {
                        GlassDivider()

                        permissionRow(
                            icon: "mic.fill",
                            iconColor: permissions.microphoneGranted ? StudioStyle.success : .secondary,
                            title: L("permissions.microphone.title"),
                            description: L("permissions.microphone.desc"),
                            isGranted: permissions.microphoneGranted,
                            isRequired: false,
                            actionTitle: L("permissions.grant"),
                            actionIcon: "mic",
                            onGrant: { permissions.requestMicrophone() }
                        )
                    }
                }
            }
        }
        .onAppear {
            permissions.refresh()
        }
        .task(id: permissions.allGranted) {
            guard !permissions.allGranted else { return }
            while !Task.isCancelled && !permissions.allGranted {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                guard !Task.isCancelled else { break }
                permissions.refresh()
            }
        }
    }

    // MARK: - Subviews

    private var headerIcon: String {
        if permissions.allGranted {
            return "checkmark.shield.fill"
        }
        return permissions.screenRecordingGranted ? "shield.lefthalf.filled" : "exclamationmark.shield.fill"
    }

    private var headerColor: Color {
        if permissions.allGranted {
            return StudioStyle.success
        }
        return permissions.screenRecordingGranted ? StudioStyle.highlight : StudioStyle.warning
    }

    private var summaryBadge: some View {
        let allGranted = permissions.allGranted
        let text = allGranted
            ? L("permissions.summary_all_granted")
            : L("permissions.summary_partial", permissions.grantedCount, permissions.totalCount)
        let color: Color = allGranted ? StudioStyle.success : (permissions.screenRecordingGranted ? StudioStyle.highlight : StudioStyle.warning)

        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.14))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(color.opacity(0.3), lineWidth: 1)
        )
        .fixedSize()
    }

    private func permissionRow(
        icon: String,
        iconColor: Color,
        title: String,
        description: String,
        isGranted: Bool,
        isRequired: Bool,
        actionTitle: String,
        actionIcon: String,
        onGrant: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(iconColor.opacity(0.14))
                    .frame(width: 30, height: 30)
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(iconColor)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(.primary)
                Text(description)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if isGranted {
                statusPill(
                    title: L("permissions.status.granted"),
                    icon: "checkmark.circle.fill",
                    color: StudioStyle.success
                )
            } else {
                HStack(spacing: 8) {
                    statusPill(
                        title: isRequired ? L("permissions.status.required") : L("permissions.status.not_granted"),
                        icon: isRequired ? "exclamationmark.triangle.fill" : "minus.circle.fill",
                        color: isRequired ? StudioStyle.warning : .secondary
                    )

                    GlassButton(title: actionTitle, icon: actionIcon, action: onGrant)
                        .fixedSize()
                }
            }
        }
    }

    private func statusPill(title: String, icon: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 11, weight: .medium))
        }
        .foregroundColor(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.12))
        )
        .fixedSize()
    }

    private var relaunchBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 13))
                .foregroundColor(StudioStyle.warning)

            Text(L("permissions.relaunch_hint"))
                .font(.system(size: 11))
                .foregroundColor(.primary.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)

            Spacer()

            GlassButton(
                title: L("permissions.restart_app"),
                icon: "arrow.clockwise"
            ) {
                permissions.relaunchApp()
            }
            .fixedSize()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioStyle.warning.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioStyle.warning.opacity(0.25), lineWidth: 1)
        )
    }
}
