import SwiftUI
import Carbon

enum CaptureTool: String, CaseIterable, Identifiable {
    case area, window, text, color, video

    var id: Self { self }
    var icon: String {
        switch self {
        case .area: "rectangle.dashed"
        case .window: "macwindow"
        case .text: "text.viewfinder"
        case .color: "eyedropper"
        case .video: "record.circle"
        }
    }

    var overlayMode: OverlayMode {
        switch self {
        case .window: .windowOnly
        case .video: .recordingArea
        default: .areaOnly
        }
    }
}

@MainActor @Observable
final class CapturePaletteState {
    var tool: CaptureTool = .area
    var atBottom = false
}

struct CapturePalette: View {
    enum Action: Hashable {
        case select(CaptureTool), screen, repeatLast, history, move, cancel

        static let numbered: [Self] = [
            .select(.area), .select(.window), .select(.text), .select(.color),
            .select(.video), .screen, .repeatLast, .history
        ]

        static func numberKey(_ code: UInt16) -> Self? {
            // Физический ряд цифр работает и на раскладках, где цифры требуют Shift.
            let index: Int
            switch Int(code) {
            case kVK_ANSI_1, kVK_ANSI_Keypad1: index = 0
            case kVK_ANSI_2, kVK_ANSI_Keypad2: index = 1
            case kVK_ANSI_3, kVK_ANSI_Keypad3: index = 2
            case kVK_ANSI_4, kVK_ANSI_Keypad4: index = 3
            case kVK_ANSI_5, kVK_ANSI_Keypad5: index = 4
            case kVK_ANSI_6, kVK_ANSI_Keypad6: index = 5
            case kVK_ANSI_7, kVK_ANSI_Keypad7: index = 6
            case kVK_ANSI_8, kVK_ANSI_Keypad8: index = 7
            default: return nil
            }
            return numbered[index]
        }
    }

    let state: CapturePaletteState
    let canRepeat: Bool
    let action: (Action) -> Void

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 2) {
                ForEach(Array(Action.numbered.enumerated()), id: \.element) { index, item in
                    if item == .screen {
                        Divider().frame(height: 28).padding(.horizontal, 2)
                    }
                    switch item {
                    case .select(let tool):
                        tile(index + 1, tool.icon, L("palette." + tool.rawValue), selected: state.tool == tool) {
                            action(item)
                        }
                    case .screen:
                        tile(index + 1, "display", L("palette.screen")) { action(item) }
                    case .repeatLast:
                        tile(index + 1, "arrow.counterclockwise", L("palette.repeat")) { action(item) }
                            .disabled(!canRepeat)
                            .opacity(canRepeat ? 1 : 0.4)
                            .help(L("menu.repeat_capture"))
                    case .history:
                        tile(index + 1, "clock.arrow.circlepath", L("palette.history")) { action(item) }
                    case .move, .cancel:
                        EmptyView()
                    }
                }
            }
            Divider()
            HStack(spacing: 5) {
                Button { action(.move) } label: {
                    Image(systemName: state.atBottom ? "arrow.up.to.line" : "arrow.down.to.line")
                        .frame(width: 28, height: 22)
                        .contentShape(Rectangle())
                }
                .help(L("palette.move"))
                .accessibilityLabel(L("palette.move"))
                Spacer(minLength: 0)
                Text(L("palette.hint." + state.tool.rawValue))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Spacer(minLength: 0)
                Button { action(.cancel) } label: {
                    Text("Esc").font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 5))
                }
                .help(L("alert.cancel"))
                .accessibilityLabel(L("alert.cancel"))
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
        }
        .padding(5)
        .background(StudioStyle.FloatingPanel(shape: RoundedRectangle(cornerRadius: 14)))
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    private func tile(_ number: Int, _ icon: String, _ title: String, selected: Bool = false,
                      perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .medium))
                    .frame(height: 20)
                    .foregroundStyle(icon == "record.circle" ? Color.red : (selected ? StudioStyle.highlight : Color.primary))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 3)
            }
            .frame(width: 62, height: 46)
            .overlay(alignment: .topTrailing) {
                Text(String(number))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(selected ? StudioStyle.highlight : Color.primary.opacity(0.72))
                    .frame(width: 14, height: 14)
                    .background(StudioStyle.field, in: RoundedRectangle(cornerRadius: 4))
                    .padding(2)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PaletteTileStyle(selected: selected))
        .accessibilityLabel("\(number) · \(title)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PaletteTileStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        PaletteTileBody(configuration: configuration, selected: selected)
    }
}

private struct PaletteTileBody: View {
    let configuration: ButtonStyle.Configuration
    let selected: Bool
    @State private var hovering = false

    var body: some View {
        configuration.label
            .foregroundStyle(selected ? StudioStyle.highlight : .primary)
            .background(selected ? StudioStyle.selection : (hovering ? StudioStyle.field : .clear),
                        in: RoundedRectangle(cornerRadius: 9))
            .opacity(configuration.isPressed ? 0.65 : 1)
            .onHover { hovering = $0 }
    }
}
