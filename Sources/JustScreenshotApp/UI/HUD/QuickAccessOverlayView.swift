import SwiftUI
import AppKit

/// Плавающий оверлей Quick Access в углу экрана
public struct QuickAccessOverlayView: View {
    public let item: CapturedItem
    public let thumbnail: NSImage?
    public let onAnnotate: () -> Void
    public let onSave: () -> Void
    public let onCopy: () -> Void
    public let onPin: () -> Void
    public let onOCR: (@escaping (String) -> Void) -> Void
    public let onDelete: () -> Void
    public let onClose: () -> Void
    public let onHover: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feedback: String?
    @State private var feedbackTask: Task<Void, Never>?
    @State private var justCopiedTask: Task<Void, Never>?
    @State private var isThumbnailHovered = false
    @State private var justCopied = false
    @State private var isRecognizingOCR = false
    @State private var detectedQR: String?
    @State private var shareAnchorBox = HUDShareAnchorBox()

    public init(
        item: CapturedItem,
        thumbnail: NSImage? = nil,
        onAnnotate: @escaping () -> Void,
        onSave: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onPin: @escaping () -> Void,
        onOCR: @escaping (@escaping (String) -> Void) -> Void,
        onDelete: @escaping () -> Void = {},
        onClose: @escaping () -> Void,
        onHover: @escaping (Bool) -> Void
    ) {
        self.item = item
        self.thumbnail = thumbnail
        self.onAnnotate = onAnnotate
        self.onSave = onSave
        self.onCopy = onCopy
        self.onPin = onPin
        self.onOCR = onOCR
        self.onDelete = onDelete
        self.onClose = onClose
        self.onHover = onHover
    }

    private var previewImage: NSImage {
        thumbnail ?? item.image
    }

    private var pixelDimensionsText: String {
        let unit = L("editor.unit_px")
        if let cg = ImageExporter.cgImage(from: item.image) {
            return "\(cg.width) × \(cg.height) \(unit)"
        }
        return "\(Int(item.image.size.width)) × \(Int(item.image.size.height)) \(unit)"
    }

    private func flash(_ text: String, autoClear: Bool = true) {
        feedbackTask?.cancel()
        feedbackTask = nil
        feedback = text
        guard autoClear else { return }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled {
                feedback = nil
            }
        }
    }

    public var body: some View {
        HStack(spacing: 12) {
            // Превью скриншота (клик открывает редактор, перетаскивание — Drag & Drop файла)
            ZStack {
                Image(nsImage: previewImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 132, height: 98)
                    .background(Color.black.opacity(0.16))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isThumbnailHovered ? StudioStyle.highlight : Color.primary.opacity(0.13),
                                lineWidth: isThumbnailHovered ? 1.5 : 1
                            )
                    )
                    .shadow(color: .black.opacity(0.28), radius: 5, x: 0, y: 2)

                if isThumbnailHovered && feedback == nil {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.38))
                        .frame(width: 132, height: 98)
                        .overlay(
                            Image(systemName: "slider.horizontal.below.square.and.square.filled")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(radius: 4)
                        )
                        .transition(.opacity)
                }

                if detectedQR != nil {
                    VStack {
                        HStack {
                            Image(systemName: "qrcode")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(4)
                                .background(Color.black.opacity(0.65))
                                .clipShape(Circle())
                                .padding(5)
                            Spacer()
                        }
                        Spacer()
                    }
                    .transition(.opacity)
                }

                if let feedback {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.82))
                        .frame(width: 132, height: 98)
                        .overlay(
                            VStack(spacing: 4) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.green)
                                Text(feedback)
                                    .font(.system(size: 11, weight: .bold))
                                    .multilineTextAlignment(.center)
                                    .foregroundStyle(.white)
                            }
                            .padding(6)
                        )
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: feedback)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: isThumbnailHovered)
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onHover { isThumbnailHovered = $0 }
            .onTapGesture(perform: onAnnotate)
            .help(L("hud.editor"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("hud.editor"))
            .accessibilityAddTraits(.isButton)
            .onDrag {
                ImageExporter.makeDragItemProvider(for: item.image)
            }

            // Правая часть: заголовок + управление и нижний ряд действий
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 6) {
                    VStack(alignment: .leading, spacing: 2) {
                        Button(action: onAnnotate) {
                            Label(L("history.edit"), systemImage: "pencil.line")
                                .foregroundStyle(StudioStyle.highlight)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .help(L("hud.editor"))
                        Text(pixelDimensionsText)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)

                        if let qr = detectedQR {
                            Button {
                                handleQRAction(qr)
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "qrcode")
                                    Text(isURL(qr) ? L("hud.qr_open_link") : L("hud.qr_copy"))
                                }
                                .font(.system(size: 10, weight: .semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.accentColor.opacity(0.18))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .help(qr)
                        }
                    }
                    Spacer(minLength: 4)

                    HStack(spacing: 5) {
                        HUDHeaderCircleButton(
                            icon: "trash",
                            tooltip: L("history.delete_button"),
                            isDestructive: true,
                            action: onDelete
                        )

                        HUDHeaderCircleButton(
                            icon: "xmark",
                            tooltip: L("editor.close"),
                            isDestructive: false,
                            action: onClose
                        )
                    }
                }

                Spacer(minLength: 0)

                HStack(spacing: 4) {
                    HUDActionIconButton(
                        icon: justCopied ? "checkmark" : "doc.on.doc",
                        style: justCopied ? .success : .primary,
                        title: L("editor.copy"),
                        tooltip: L("editor.copy")
                    ) {
                        onCopy()
                        flash(L("hud.copied"))
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { justCopied = true }
                        justCopiedTask?.cancel()
                        justCopiedTask = Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.4))
                            guard !Task.isCancelled else { return }
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) { justCopied = false }
                        }
                    }

                    HUDActionIconButton(
                        icon: "arrow.down.to.line",
                        style: .secondary,
                        tooltip: L("hud.save_as"),
                        action: onSave
                    )

                    HUDActionIconButton(
                        icon: "pin",
                        style: .secondary,
                        tooltip: L("hud.pin_top"),
                        action: onPin
                    )

                    HUDActionIconButton(
                        icon: "text.viewfinder",
                        style: .secondary,
                        tooltip: L("hud.ocr_button")
                    ) {
                        guard !isRecognizingOCR else { return }
                        isRecognizingOCR = true
                        flash(L("hud.recognizing"), autoClear: false)
                        onOCR { text in
                            isRecognizingOCR = false
                            flash(text.isEmpty ? L("hud.ocr_not_found") : L("hud.ocr_copied", text.count))
                        }
                    }

                    HUDActionIconButton(
                        icon: "square.and.arrow.up",
                        style: .secondary,
                        tooltip: L("hud.share")
                    ) {
                        shareImage()
                    }
                }
            }
            .frame(width: 234)
        }
        .padding(12)
        .frame(width: HUDStackManager.width, height: HUDStackManager.height)
        .background(StudioStyle.FloatingPanel(shape: RoundedRectangle(cornerRadius: 18, style: .continuous)))
        .onHover(perform: onHover)
        .onDisappear {
            feedbackTask?.cancel()
            feedbackTask = nil
            justCopiedTask?.cancel()
            justCopiedTask = nil
        }
        .background(HUDShareAnchorView(box: shareAnchorBox))
        .task {
            let found = await TextRecognizer.detectQRCodes(in: item.image)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                detectedQR = found.first
            }
        }
    }

    private func isURL(_ str: String) -> Bool {
        guard let url = URL(string: str), let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "http" || scheme == "https"
    }

    private func handleQRAction(_ qr: String) {
        ImageExporter.copyText(qr)
        if isURL(qr), let url = URL(string: qr) {
            NSWorkspace.shared.open(url)
            flash(L("hud.qr_opened"))
        } else {
            flash(L("hud.qr_copied"))
        }
    }

    private func shareImage() {
        let picker = NSSharingServicePicker(items: [item.image])
        let anchorView = shareAnchorBox.view
            ?? NSApp.keyWindow?.contentView
            ?? NSApp.windows.first(where: { $0.title == JustScreenshotWindowTitles.quickAccessHUD })?.contentView
        if let anchorView {
            let rect = NSRect(x: anchorView.bounds.midX, y: anchorView.bounds.midY, width: 1, height: 1)
            picker.show(relativeTo: rect, of: anchorView, preferredEdge: .minY)
        }
    }
}

private final class HUDShareAnchorBox {
    weak var view: NSView?
}

private struct HUDShareAnchorView: NSViewRepresentable {
    let box: HUDShareAnchorBox

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        box.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
    }
}

// MARK: - Кнопки плашки Quick Access HUD

private struct HUDHeaderCircleButton: View {
    let icon: String
    let tooltip: String
    let isDestructive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(width: 26, height: 26)
                .background(
                    Circle()
                        .fill(backgroundColor)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }

    private var foregroundColor: Color {
        if isDestructive {
            return isHovered ? .white : .secondary
        }
        return isHovered ? .primary : .secondary
    }

    private var backgroundColor: Color {
        if isDestructive {
            return isHovered ? Color.red.opacity(0.85) : Color.clear
        }
        return isHovered ? Color.primary.opacity(0.18) : Color.clear
    }
}

private struct HUDActionIconButton: View {
    enum Style {
        case primary
        case secondary
        case success
    }

    let icon: String
    let style: Style
    var title: String? = nil
    let tooltip: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let title {
                    ViewThatFits(in: .horizontal) {
                        Label(title, systemImage: icon).fixedSize()
                        Text(title).lineLimit(1).minimumScaleFactor(0.85)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7)
                } else {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                }
            }
                .frame(width: title == nil ? 32 : 90, height: 32)
                .foregroundStyle(foregroundColor)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(backgroundColor)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(borderColor, lineWidth: 0.8)
                        )
                )
                .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }

    private var foregroundColor: Color {
        switch style {
        case .primary, .success:
            return .white
        case .secondary:
            return .primary
        }
    }

    private var backgroundColor: Color {
        switch style {
        case .primary:
            return isHovered ? StudioStyle.accent.opacity(0.90) : StudioStyle.accent
        case .success:
            return Color.green
        case .secondary:
            return isHovered ? Color.primary.opacity(0.16) : Color.primary.opacity(0.08)
        }
    }

    private var borderColor: Color {
        switch style {
        case .primary, .success:
            return Color.white.opacity(0.2)
        case .secondary:
            return Color.primary.opacity(isHovered ? 0.22 : 0.03)
        }
    }
}
