import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Quartz

/// Фильтр элементов истории
public enum HistoryFilter: String, CaseIterable, Identifiable {
    case all
    case photos
    case videos

    public var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .all: return L("history.filter.all")
        case .photos: return L("history.filter.photos")
        case .videos: return L("history.filter.videos")
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .photos: return "camera.viewfinder"
        case .videos: return "video.fill"
        }
    }
}

/// Окно истории снимков и видеозаписей в стиле Liquid Glass
public struct HistoryWindowView: View {
    private static let gridColumns = [GridItem(.adaptive(minimum: 250, maximum: 320), spacing: 14)]

    private var store = HistoryStore.shared

    public let onEdit: (HistoryEntry) -> Void
    public let onPin: (HistoryEntry) -> Void
    public let onCopy: (HistoryEntry) -> Void

    @State private var selectedFilter: HistoryFilter = .all
    @State private var searchText: String = ""
    @State private var confirmClear = false
    @State private var selectedEntryID: UUID?
    @State private var selectedEntryIDs: Set<UUID> = []
    @State private var undoEntry: HistoryEntry?
    @State private var undoHideTask: Task<Void, Never>?
    @FocusState private var isSearchFocused: Bool
    @Namespace private var filterNamespace

    public init(
        onEdit: @escaping (HistoryEntry) -> Void,
        onPin: @escaping (HistoryEntry) -> Void,
        onCopy: @escaping (HistoryEntry) -> Void
    ) {
        self.onEdit = onEdit
        self.onPin = onPin
        self.onCopy = onCopy
    }

    private func entriesSummary() -> (all: Int, photos: Int, videos: Int, visible: [HistoryEntry]) {
        var photos = 0
        var videos = 0
        var visible: [HistoryEntry] = []
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let dateFormatter = DateFormatter()
        dateFormatter.locale = LocalizationManager.shared.currentLanguage.locale
        dateFormatter.dateStyle = .medium
        dateFormatter.timeStyle = .short

        for entry in store.entries {
            switch entry.kind {
            case .image: photos += 1
            case .video: videos += 1
            }

            let matchesFilter: Bool = switch selectedFilter {
            case .all: true
            case .photos: entry.kind == .image
            case .videos: entry.kind == .video
            }
            guard matchesFilter else { continue }

            if query.isEmpty {
                visible.append(entry)
            } else if matchesQuery(entry, query: query, dateFormatter: dateFormatter) {
                visible.append(entry)
            }
        }
        return (store.entries.count, photos, videos, visible)
    }

    private func matchesQuery(_ entry: HistoryEntry, query: String, dateFormatter: DateFormatter) -> Bool {
        let filename = store.fileURL(for: entry).lastPathComponent.lowercased()
        if filename.contains(query) { return true }

        let dims = "\(entry.width)x\(entry.height) \(entry.width)×\(entry.height)"
        if dims.contains(query) { return true }

        let kindLabel = (entry.kind == .video ? L("history.filter.videos") : L("history.filter.photos")).lowercased()
        if kindLabel.contains(query) { return true }

        if entry.kind == .video, ("video mp4".contains(query)) { return true }
        if entry.kind == .image, ("photo image png screenshot".contains(query)) { return true }

        let dateStr = dateFormatter.string(from: entry.date).lowercased()
        return dateStr.contains(query)
    }

    private struct DateSection: Identifiable {
        let id: String
        let title: String
        let entries: [HistoryEntry]
    }

    private func groupByDate(_ entries: [HistoryEntry]) -> [DateSection] {
        let calendar = Calendar.current
        var today: [HistoryEntry] = []
        var yesterday: [HistoryEntry] = []
        var thisWeek: [HistoryEntry] = []
        var earlier: [HistoryEntry] = []

        for entry in entries {
            if calendar.isDateInToday(entry.date) {
                today.append(entry)
            } else if calendar.isDateInYesterday(entry.date) {
                yesterday.append(entry)
            } else if calendar.isDate(entry.date, equalTo: Date(), toGranularity: .weekOfYear) {
                thisWeek.append(entry)
            } else {
                earlier.append(entry)
            }
        }

        var result: [DateSection] = []
        if !today.isEmpty { result.append(DateSection(id: "today", title: L("history.group.today"), entries: today)) }
        if !yesterday.isEmpty { result.append(DateSection(id: "yesterday", title: L("history.group.yesterday"), entries: yesterday)) }
        if !thisWeek.isEmpty { result.append(DateSection(id: "week", title: L("history.group.this_week"), entries: thisWeek)) }
        if !earlier.isEmpty { result.append(DateSection(id: "earlier", title: L("history.group.earlier"), entries: earlier)) }
        return result
    }

    private func toggleSelection(for entry: HistoryEntry) {
        let commandHeld = NSEvent.modifierFlags.contains(.command)
        if commandHeld {
            if selectedEntryIDs.contains(entry.id) {
                selectedEntryIDs.remove(entry.id)
                if selectedEntryID == entry.id {
                    selectedEntryID = selectedEntryIDs.first
                }
            } else {
                selectedEntryIDs.insert(entry.id)
                selectedEntryID = entry.id
            }
        } else {
            selectedEntryID = entry.id
            selectedEntryIDs = [entry.id]
        }
    }

    private func deleteSelectedEntries(in visible: [HistoryEntry]) {
        let ids = selectedEntryIDs.isEmpty ? (selectedEntryID.map { [$0] } ?? []) : Array(selectedEntryIDs)
        guard !ids.isEmpty else { return }
        if ids.count == 1, let entry = visible.first(where: { $0.id == ids[0] }) {
            scheduleUndoableDelete(entry)
        } else {
            for id in ids {
                store.delete(id: id)
            }
        }
        selectedEntryID = nil
        selectedEntryIDs.removeAll()
    }

    public var body: some View {
        let summary = entriesSummary()
        let sections = groupByDate(summary.visible)

        ZStack {
            GlassWindowBackground(showSpecularRim: false)

            VStack(spacing: 0) {
                headerBar(allCount: summary.all, photosCount: summary.photos, videosCount: summary.videos)

                GlassDivider(isHeaderSeparator: true)

                if summary.visible.isEmpty {
                    emptyStateView
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 18) {
                            ForEach(sections) { section in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(section.title)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 4)

                                    LazyVGrid(columns: Self.gridColumns, spacing: 14) {
                                        ForEach(section.entries) { entry in
                                            HistoryCard(
                                                entry: entry,
                                                isSelected: selectedEntryID == entry.id || selectedEntryIDs.contains(entry.id),
                                                onSelect: { toggleSelection(for: entry) },
                                                onEdit: { onEdit(entry) },
                                                onPin: { onPin(entry) },
                                                onCopy: { onCopy(entry) },
                                                onDelete: { scheduleUndoableDelete(entry) }
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(18)
                    }
                }
            }

            if let pending = undoEntry {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(L("history.deleted_toast"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                        Button(L("history.undo_delete")) {
                            undoHideTask?.cancel()
                            store.undoDelete(id: pending.id)
                            withAnimation(.easeOut(duration: 0.18)) {
                                undoEntry = nil
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .padding(.bottom, 18)
                }
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(minWidth: 720, minHeight: 460)
        .background(
            Group {
                Button("") { isSearchFocused = true }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("") {
                    guard !isSearchFocused,
                          let id = selectedEntryID,
                          let entry = summary.visible.first(where: { $0.id == id }) else { return }
                    onCopy(entry)
                }
                .keyboardShortcut("c", modifiers: [.command])
                Button("") {
                    guard !isSearchFocused else { return }
                    deleteSelectedEntries(in: summary.visible)
                }
                .keyboardShortcut(.delete, modifiers: [])
                Button("") {
                    guard !isSearchFocused,
                          let id = selectedEntryID,
                          let entry = summary.visible.first(where: { $0.id == id }),
                          let url = store.existingFileURL(for: entry) else { return }
                    HistoryQuickLookCoordinator.shared.preview(url: url)
                }
                .keyboardShortcut(.space, modifiers: [])
                Button("") {
                    guard !isSearchFocused,
                          let id = selectedEntryID,
                          let entry = summary.visible.first(where: { $0.id == id }) else { return }
                    onEdit(entry)
                }
                .keyboardShortcut(.return, modifiers: [])
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        .onAppear {
            store.pruneMissingFiles()
        }
        .onDisappear {
            undoHideTask?.cancel()
        }
        .confirmationDialog(
            L("history.clear_confirm_title"),
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button(L("history.clear_all"), role: .destructive) { store.clear() }
            Button(L("alert.cancel"), role: .cancel) {}
        } message: {
            Text(L("history.clear_confirm_message"))
        }
    }

    private func scheduleUndoableDelete(_ entry: HistoryEntry) {
        if selectedEntryID == entry.id {
            selectedEntryID = nil
        }
        store.scheduleDelete(entry, undoWindowSeconds: 5.0)
        undoHideTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) {
            undoEntry = entry
        }
        undoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                if undoEntry?.id == entry.id {
                    undoEntry = nil
                }
            }
        }
    }

    private var emptyStateView: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.accentColor.opacity(0.12))
                    .frame(width: 64, height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.3), lineWidth: 1)
                    )
                Image(systemName: isSearching ? "magnifyingglass" : (selectedFilter == .videos ? "video.slash" : "photo.on.rectangle.angled"))
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            Text(isSearching ? L("history.empty_search_title") : (selectedFilter == .videos ? L("history.empty_videos_title") : L("history.empty_title")))
                .font(.title3.weight(.semibold))
            Text(isSearching ? L("history.empty_search_subtitle") : (selectedFilter == .videos ? L("history.empty_videos_subtitle") : L("history.empty_subtitle")))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if isSearching {
                GlassButton(title: L("history.clear_search"), icon: "xmark.circle") {
                    searchText = ""
                }
                .padding(.top, 4)
            } else if selectedFilter != .videos {
                GlassButton(title: L("menu.capture_area"), icon: "crop") {
                    AppWindowManager.shared.startAreaCapture()
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header Bar

    private func headerBar(allCount: Int, photosCount: Int, videosCount: Int) -> some View {
        HStack(spacing: 8) {
            Spacer()
                .frame(width: 72)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                ForEach(HistoryFilter.allCases) { filter in
                    let isSelected = selectedFilter == filter
                    let filterCount: Int = switch filter {
                    case .all: allCount
                    case .photos: photosCount
                    case .videos: videosCount
                    }
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.76)) {
                            selectedFilter = filter
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: filter.icon)
                                .font(.system(size: 11, weight: .semibold))
                            Text(filter.title)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)

                            Text("\(filterCount)")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(isSelected ? Color.accentColor.opacity(0.3) : Color.white.opacity(0.08))
                                )
                        }
                        .foregroundColor(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color.accentColor.opacity(0.24),
                                                Color.accentColor.opacity(0.12)
                                            ],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .overlay(
                                        Capsule(style: .continuous)
                                            .strokeBorder(
                                                LinearGradient(
                                                    colors: [
                                                        Color.accentColor.opacity(0.55),
                                                        Color.accentColor.opacity(0.20)
                                                    ],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                ),
                                                lineWidth: 1
                                            )
                                    )
                                    .matchedGeometryEffect(id: "activeHistoryFilter", in: filterNamespace)
                                    .shadow(color: Color.accentColor.opacity(0.2), radius: 6, x: 0, y: 2)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            stops: [
                                .init(color: Color.white.opacity(0.35), location: 0.0),
                                .init(color: Color.white.opacity(0.12), location: 0.5),
                                .init(color: Color.white.opacity(0.04), location: 1.0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.08), radius: 6, x: 0, y: 2)
            .fixedSize()

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField(L("history.search_placeholder"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($isSearchFocused)
                    .frame(minWidth: 110, maxWidth: 180)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(L("history.clear_search"))
                    .accessibilityLabel(L("history.clear_search"))
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
            )

            GlassButton(
                title: selectedEntryIDs.count > 1 ? "\(L("history.delete_button")) (\(selectedEntryIDs.count))" : L("history.clear_all"),
                icon: "trash",
                role: .destructive
            ) {
                if selectedEntryIDs.count > 1 {
                    deleteSelectedEntries(in: store.entries)
                } else {
                    confirmClear = true
                }
            }
            .disabled(store.entries.isEmpty)
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(height: 56)
    }
}

// MARK: - History Card

private struct HistoryCard: View {
    let entry: HistoryEntry
    let isSelected: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void
    let onPin: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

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
        onDelete: @escaping () -> Void
    ) {
        self.entry = entry
        self.isSelected = isSelected
        self.onSelect = onSelect
        self.onEdit = onEdit
        self.onPin = onPin
        self.onCopy = onCopy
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

                // Панель быстрых действий при наведении
                if hovering {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.black.opacity(0.42))

                    HStack(spacing: 4) {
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
            .task(id: entry.id) {
                if thumbnail == nil {
                    let loaded = await store.thumbnailAsync(for: entry)
                    guard !Task.isCancelled else { return }
                    if let loaded {
                        thumbnail = loaded
                        thumbnailLoadFailed = false
                    } else {
                        thumbnailLoadFailed = true
                    }
                }
            }
            .onDisappear {
                copiedFeedbackTask?.cancel()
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
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        stops: [
                            .init(color: (hovering || isSelected) ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.28), location: 0.0),
                            .init(color: (hovering || isSelected) ? Color.accentColor.opacity(0.35) : Color.white.opacity(0.08), location: 0.4),
                            .init(color: Color.white.opacity(0.02), location: 1.0)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: (hovering || isSelected) ? 1.5 : 1
                )
        )
        .shadow(color: Color.black.opacity(hovering ? 0.12 : 0.04), radius: hovering ? 8 : 4, x: 0, y: hovering ? 4 : 2)
        .animation(.easeOut(duration: 0.18), value: hovering)
        .contextMenu {
            Button(L("history.edit"), action: onEdit)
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
        withAnimation(.easeInOut(duration: 0.15)) {
            copiedFeedback = true
        }
        copiedFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.15)) {
                copiedFeedback = false
            }
        }
    }

    private static func formatDuration(_ seconds: Double) -> String {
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

private struct HistoryCardActionButton: View {
    let icon: String
    let title: String
    var isDestructive: Bool = false
    var isSuccess: Bool = false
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
private final class HistoryQuickLookCoordinator: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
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
