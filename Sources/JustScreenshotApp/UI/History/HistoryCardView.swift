import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Quartz

// MARK: - History Card

struct HistoryCard: View {
    let entry: HistoryEntry
    let isSelected: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onPin: () -> Void
    let onCopy: () -> Void
    let onToggleFavorite: () -> Void
    let onDelete: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var store = HistoryStore.shared
    private var localization = LocalizationManager.shared
    @State private var thumbnail: NSImage?
    @State private var thumbnailLoadFailed = false
    @State private var hovering = false
    @State private var copiedFeedback = false
    @State private var copiedFeedbackTask: Task<Void, Never>?

    init(
        entry: HistoryEntry,
        isSelected: Bool = false,
        onSelect: @escaping () -> Void = {},
        onEdit: @escaping () -> Void,
        onPin: @escaping () -> Void,
        onCopy: @escaping () -> Void,
        onToggleFavorite: @escaping () -> Void = {},
        onDelete: @escaping () -> Void
    ) {
        self.entry = entry
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.onEdit = onEdit
        self.onPin = onPin
        self.onCopy = onCopy
        self.onToggleFavorite = onToggleFavorite
        self.onDelete = onDelete
        _thumbnail = State(initialValue: HistoryStore.shared.cachedThumbnail(for: entry))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.black.opacity(0.2))

                if let thumb = thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(6)
                } else if thumbnailLoadFailed {
                    Image(systemName: entry.kind == .video ? "video.slash" : "photo")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .scaleEffect(0.6)
                }

                // Бейдж видео с длительностью в углу превью
                if entry.kind == .video {
                    VStack {
                        HStack {
                            HStack(spacing: 4) {
                                Image(systemName: "video.fill")
                                    .font(.system(size: 10, weight: .bold))
                                if let duration = entry.duration {
                                    Text(Self.formatDuration(duration))
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                } else {
                                    Text("MP4")
                                        .font(.system(size: 10, weight: .semibold))
                                }
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                Capsule()
                                    .fill(Color.black.opacity(0.72))
                            )
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(8)
                }

                // Бейдж избранного в правом верхнем углу превью
                if entry.isFavorite && !hovering {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: "star.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.yellow)
                                .padding(5)
                                .background(Circle().fill(Color.black.opacity(0.68)))
                        }
                        Spacer()
                    }
                    .padding(8)
                }

                // Панель быстрых действий при наведении
                if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.42))

                    HStack(spacing: 4) {
                        HistoryCardActionButton(
                            icon: entry.isFavorite ? "star.fill" : "star",
                            title: entry.isFavorite ? L("history.unfavorite") : L("history.favorite"),
                            tint: entry.isFavorite ? .yellow : nil,
                            action: onToggleFavorite
                        )

                        HistoryCardActionButton(
                            icon: entry.kind == .video ? "film" : "pencil.tip.crop.circle",
                            title: L("history.edit"),
                            action: onEdit
                        )

                        HistoryCardActionButton(
                            icon: copiedFeedback ? "checkmark" : "doc.on.doc",
                            title: L("editor.copy"),
                            isSuccess: copiedFeedback
                        ) {
                            triggerCopy()
                        }

                        HistoryCardActionButton(
                            icon: "arrow.down.to.line",
                            title: L("hud.save_as")
                        ) {
                            store.saveAs(entry)
                        }

                        if entry.kind == .image {
                            HistoryCardActionButton(
                                icon: "pin",
                                title: L("history.pin"),
                                action: onPin
                            )
                        }

                        HistoryCardActionButton(
                            icon: "folder",
                            title: L("history.reveal_finder")
                        ) {
                            store.revealInFinder(entry)
                        }

                        HistoryCardActionButton(
                            icon: "trash",
                            title: L("history.delete_button"),
                            isDestructive: true,
                            action: onDelete
                        )
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(
                        Capsule()
                            .fill(.ultraThinMaterial)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.3), radius: 6, x: 0, y: 2)
                }
            }
            .frame(height: 145)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(count: 2, perform: onEdit)
            .onTapGesture(count: 1, perform: onSelect)
            .onDrag {
                if let url = store.existingFileURL(for: entry) {
                    return NSItemProvider(object: url as NSURL)
                }
                let entryID = entry.id
                let targetEntry = entry
                let provider = NSItemProvider()
                provider.registerFileRepresentation(
                    forTypeIdentifier: UTType.fileURL.identifier,
                    fileOptions: [.openInPlace],
                    visibility: .all
                ) { completion in
                    Task { @MainActor in
                        await HistoryStore.shared.waitForPendingWrite(id: entryID)
                        completion(HistoryStore.shared.existingFileURL(for: targetEntry), false, nil)
                    }
                    return nil
                }
                return provider
            }
            .task(id: "\(entry.id.uuidString)-\(entry.date.timeIntervalSinceReferenceDate)-\(entry.width)x\(entry.height)") {
                if let cached = store.cachedThumbnail(for: entry) {
                    thumbnail = cached
                    thumbnailLoadFailed = false
                    return
                }
                let loaded = await store.thumbnailAsync(for: entry)
                guard !Task.isCancelled else { return }
                if let loaded {
                    thumbnail = loaded
                    thumbnailLoadFailed = false
                } else {
                    thumbnailLoadFailed = true
                }
            }
            .onDisappear {
                copiedFeedbackTask?.cancel()
                copiedFeedback = false
                thumbnail = nil
            }

            HStack(spacing: 6) {
                Image(systemName: entry.kind == .video ? "video.fill" : "photo")
                    .font(.system(size: 10))
                    .foregroundStyle(entry.kind == .video ? Color.accentColor : Color.secondary)
                Text(entry.date, format: .dateTime.day().month().hour().minute())
                    .environment(\.locale, localization.currentLanguage.locale)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Text("\(entry.width) × \(entry.height)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(StudioStyle.panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(isSelected ? StudioStyle.highlight : Color.primary.opacity(hovering ? 0.25 : 0.08),
                              lineWidth: isSelected ? 2 : 1)
        }
        .shadow(color: Color.black.opacity(hovering ? 0.12 : 0.04), radius: hovering ? 8 : 4, x: 0, y: hovering ? 4 : 2)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: hovering)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.kind == .video ? L("history.filter.videos") : L("history.filter.photos")), \(entry.width) × \(entry.height)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(named: Text(L("history.edit")), onEdit)
        .accessibilityAction(named: Text(L("editor.copy"))) { triggerCopy() }
        .accessibilityAction(named: Text(L("history.delete_button")), onDelete)
        .contextMenu {
            Button(L("history.edit"), action: onEdit)
            Button(entry.isFavorite ? L("history.unfavorite") : L("history.favorite"), action: onToggleFavorite)
            Button(L("editor.copy")) { triggerCopy() }
            Button(L("hud.save_as")) { store.saveAs(entry) }
            if entry.kind == .image {
                Button(L("history.pin"), action: onPin)
            }
            Button(L("history.reveal_finder")) { store.revealInFinder(entry) }
            Divider()
            Button(L("history.delete_button"), role: .destructive, action: onDelete)
        }
    }

    private func triggerCopy() {
        onCopy()
        copiedFeedbackTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
            copiedFeedback = true
        }
        copiedFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                copiedFeedback = false
            }
        }
    }

    nonisolated static func formatDuration(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

struct HistoryCardActionButton: View {
    let icon: String
    let title: String
    var isDestructive: Bool = false
    var isSuccess: Bool = false
    var tint: Color? = nil
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .foregroundStyle(foregroundColor)
                .background(
                    Circle()
                        .fill(backgroundColor)
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(title)
        .accessibilityLabel(title)
    }

    private var foregroundColor: Color {
        if let tint { return tint }
        if isSuccess { return .green }
        if isDestructive { return isHovered ? .white : .red }
        return .white
    }

    private var backgroundColor: Color {
        if isSuccess { return Color.green.opacity(0.22) }
        if isDestructive { return isHovered ? Color.red.opacity(0.85) : Color.red.opacity(0.22) }
        return isHovered ? Color.white.opacity(0.3) : Color.white.opacity(0.12)
    }
}

@MainActor
final class HistoryQuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    static let shared = HistoryQuickLookCoordinator()
    private var previewURL: URL?

    func preview(url: URL) {
        self.previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        if panel.isVisible {
            panel.reloadData()
        } else {
            panel.dataSource = self
            panel.delegate = self
            panel.makeKeyAndOrderFront(nil)
        }
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURL == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated { previewURL as NSURL? }
    }
}
