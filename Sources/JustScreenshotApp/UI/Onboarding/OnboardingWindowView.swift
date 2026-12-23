import SwiftUI

/// Короткий онбординг при первом запуске (2 шага: разрешения и основные хоткеи)
public struct OnboardingWindowView: View {
    public let onFinish: () -> Void
    @State private var step: Int = 0
    var settings = AppSettings.shared

    public init(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
    }

    public var body: some View {
        ZStack {
            GlassWindowBackground(showSpecularRim: true)

            VStack(spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(StudioStyle.action, in: RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("onboarding.title"))
                            .font(.title2.weight(.bold))
                        Text(L("onboarding.subtitle"))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                ScrollView {
                    Group {
                        if step == 0 {
                            PermissionsStatusCard()
                        } else {
                            GlassCard {
                                VStack(alignment: .leading, spacing: 16) {
                                    hotkeyRow(icon: "camera.viewfinder", title: L("palette.title"),
                                              shortcut: settings.captureShortcut.displayString)
                                    Text(L("palette.intro")).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.automatic)

                HStack {
                    HStack(spacing: 6) {
                        Circle().fill(step == 0 ? StudioStyle.accent : Color.secondary.opacity(0.35)).frame(width: 7, height: 7)
                        Circle().fill(step == 1 ? StudioStyle.accent : Color.secondary.opacity(0.35)).frame(width: 7, height: 7)
                    }

                    Spacer()

                    if step > 0 {
                        GlassButton(title: L("onboarding.back"), icon: "chevron.left") {
                            withAnimation(.easeInOut(duration: 0.2)) { step = 0 }
                        }
                    }

                    Button {
                        if step == 0 {
                            withAnimation(.easeInOut(duration: 0.2)) { step = 1 }
                        } else {
                            settings.hasCompletedOnboarding = true
                            onFinish()
                        }
                    } label: {
                        Text(step == 0 ? L("onboarding.next") : L("onboarding.done"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(StudioStyle.action, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(24)
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 500, idealHeight: 560)
    }

    private func hotkeyRow(icon: String, title: String, shortcut: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(StudioStyle.highlight)
                .frame(width: 24)
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Spacer()
            Text(shortcut)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.08)))
        }
    }
}
