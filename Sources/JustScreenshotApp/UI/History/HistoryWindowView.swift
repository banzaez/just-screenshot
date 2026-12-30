import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Quartz

/// Фильтр элементов истории
public enum HistoryFilter: String, CaseIterable, Identifiable {
    case all
    case favorites
    case photos
    case videos

    public var id: String { rawValue }

    @MainActor
    var title: String {
        switch self {
        case .all: return L("history.filter.all")
        case .favorites: return L("history.filter.favorites")
        case .photos: return L("history.filter.photos")
        case .videos: return L("history.filter.videos")
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .favorites: return "star.fill"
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedFilter: HistoryFilter = .all
    @State private var searchText: String = ""
    @State private var confirmClear = false
    @State private var selectedEntryID: UUID?
    @State private var selectedEntryIDs: Set<UUID> = []
    @State private var undoEntries: [HistoryEntry] = []
    @State private var undoHideTask: Task<Void, Never>?
    @State private var showCopiedToast = false
    @State private var copiedToastTask: Task<Void, Never>?
    @State private var totalStorageBytes: Int64 = 0
    @FocusState private var isSearchFocused: Bool
    @Namespace private var filterNamespace

    private static var cachedDateFormatterLocaleID: String?
    private static var cachedDateFormatter: DateFormatter?

    private static func sharedDateFormatter(for locale: Locale) -> DateFormatter {
        if let existing = cachedDateFormatter, cachedDateFormatterLocaleID == locale.identifier {
            return existing
        }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        cachedDateFormatterLocaleID = locale.identifier
        cachedDateFormatter = formatter
        return formatter
    }

    public init(
        onEdit: @escaping (HistoryEntry) -> Void,
        onPin: @escaping (HistoryEntry) -> Void,
        onCopy: @escaping (HistoryEntry) -> Void
    ) {
        self.onEdit = onEdit
        self.onPin = onPin
        self.onCopy = onCopy
    }

    private func entriesSummary() -> (all: Int, favorites: Int, photos: Int, videos: Int, visible: [HistoryEntry]) {
        var favorites = 0
        var photos = 0
        var videos = 0
        var visible: [HistoryEntry] = []
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let dateFormatter = Self.sharedDateFormatter(for: LocalizationManager.shared.currentLanguage.locale)

        for entry in store.entries {
            if entry.isFavorite { favorites += 1 }
            switch entry.kind {
            case .image: photos += 1
            case .video: videos += 1
            }

            let matchesFilter: Bool = switch selectedFilter {
            case .all: true
            case .favorites: entry.isFavorite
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
        return (store.entries.count, favorites, photos, videos, visible)
    }

    private func matchesQuery(_ entry: HistoryEntry, query: String, dateFormatter: DateFormatter) -> Bool {
        if let ocr = entry.ocrText?.lowercased(), ocr.contains(query) { return true }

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
        let now = Date()
        var today: [HistoryEntry] = []
        var yesterday: [HistoryEntry] = []
        var thisWeek: [HistoryEntry] = []
        var earlier: [HistoryEntry] = []

        for entry in entries {
            if calendar.isDateInToday(entry.date) {
                today.append(entry)
            } else if calendar.isDateInYesterday(entry.date) {
                yesterday.append(entry)
            } else if calendar.isDate(entry.date, equalTo: now, toGranularity: .weekOfYear) {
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
        let ids = Set(selectedEntryIDs.isEmpty ? (selectedEntryID.map { [$0] } ?? []) : Array(selectedEntryIDs))
        guard !ids.isEmpty else { return }
        let entriesToDelete = visible.filter { ids.contains($0.id) }
        guard !entriesToDelete.isEmpty else {
            selectedEntryID = nil
            selectedEntryIDs.removeAll()
            return
        }
        scheduleUndoableDelete(entriesToDelete)
        selectedEntryID = nil
        selectedEntryIDs.removeAll()
    }

    private func moveSelection(by delta: Int, in visible: [HistoryEntry]) {
        guard !visible.isEmpty else { return }
        let nextIndex: Int
        if let currentID = selectedEntryID,
           let currentIndex = visible.firstIndex(where: { $0.id == currentID }) {
            nextIndex = max(0, min(visible.count - 1, currentIndex + delta))
        } else {
            nextIndex = delta >= 0 ? 0 : visible.count - 1
        }
        let target = visible[nextIndex]
        selectedEntryID = target.id
        selectedEntryIDs = [target.id]
    }

    private func triggerCopiedToast() {
        copiedToastTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            showCopiedToast = true
        }
        copiedToastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                showCopiedToast = false
            }
        }
    }

    public var body: some View {
        let summary = entriesSummary()
        let sections = groupByDate(summary.visible)

        ZStack {
            GlassWindowBackground(showSpecularRim: false)

            VStack(spacing: 0) {
                headerBar(
                    allCount: summary.all,
                    favoritesCount: summary.favorites,
                    photosCount: summary.photos,
                    videosCount: summary.videos,
                    visible: summary.visible
                )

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
                                                onToggleFavorite: { store.toggleFavorite(id: entry.id) },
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

            if !undoEntries.isEmpty {
                VStack {
                    Spacer()
                    HStack(spacing: 12) {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(undoEntries.count > 1 ? "\(L("history.deleted_toast")) (\(undoEntries.count))" : L("history.deleted_toast"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                        Button(L("history.undo_delete")) {
                            undoHideTask?.cancel()
                            let toRestore = undoEntries
                            for entry in toRestore {
                                store.undoDelete(id: entry.id)
                            }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                                undoEntries.removeAll()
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
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            } else if showCopiedToast {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                        Text(L("hud.copied"))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.primary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(.ultraThinMaterial))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                    .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                    .padding(.bottom, 18)
                }
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(minWidth: 720, maxWidth: .infinity, minHeight: 460, maxHeight: .infinity)
        .background(
            Group {
                Button("") { isSearchFocused = true }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("") {
                    if !searchText.isEmpty {
                        searchText = ""
                        isSearchFocused = false
                    } else if isSearchFocused {
                        isSearchFocused = false
                    } else {
                        selectedEntryID = nil
                        selectedEntryIDs.removeAll()
                    }
                }
                .keyboardShortcut(.escape, modifiers: [])
                if !isSearchFocused {
                    Button("") {
                        selectedEntryIDs = Set(summary.visible.map(\.id))
                        if selectedEntryID == nil {
                            selectedEntryID = summary.visible.first?.id
                        }
                    }
                    .keyboardShortcut("a", modifiers: [.command])
                    Button("") {
                        guard let id = selectedEntryID,
                              let entry = summary.visible.first(where: { $0.id == id }) else { return }
                        onCopy(entry)
                        triggerCopiedToast()
                    }
                    .keyboardShortcut("c", modifiers: [.command])
                    Button("") { moveSelection(by: -1, in: summary.visible) }
                        .keyboardShortcut(.leftArrow, modifiers: [])
                    Button("") { moveSelection(by: 1, in: summary.visible) }
                        .keyboardShortcut(.rightArrow, modifiers: [])
                    Button("") { moveSelection(by: -3, in: summary.visible) }
                        .keyboardShortcut(.upArrow, modifiers: [])
                    Button("") { moveSelection(by: 3, in: summary.visible) }
                        .keyboardShortcut(.downArrow, modifiers: [])
                    Button("") { deleteSelectedEntries(in: summary.visible) }
                        .keyboardShortcut(.delete, modifiers: [])
                    Button("") {
                        guard let id = selectedEntryID,
                              let entry = summary.visible.first(where: { $0.id == id }),
                              let url = store.existingFileURL(for: entry) else { return }
                        HistoryQuickLookCoordinator.shared.preview(url: url)
                    }
                    .keyboardShortcut(.space, modifiers: [])
                    Button("") {
                        guard let id = selectedEntryID,
                              let entry = summary.visible.first(where: { $0.id == id }) else { return }
                        onEdit(entry)
                    }
                    .keyboardShortcut(.return, modifiers: [])
                }
            }
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        )
        .onChange(of: selectedFilter) { _, _ in
            selectedEntryID = nil
            selectedEntryIDs.removeAll()
        }
        .onChange(of: searchText) { _, _ in
            selectedEntryID = nil
            selectedEntryIDs.removeAll()
        }
        .onAppear {
            store.pruneMissingFiles()
        }
        .task {
            await store.enforceRetentionPolicy()
            totalStorageBytes = await store.calculateTotalStorageBytes()
        }
        .task(id: "\(store.entries.count)-\(store.entries.first?.date.timeIntervalSinceReferenceDate ?? 0)") {
            totalStorageBytes = await store.calculateTotalStorageBytes()
        }
        .onDisappear {
            undoHideTask?.cancel()
            copiedToastTask?.cancel()
        }
        .confirmationDialog(
            L("history.clear_confirm_title"),
            isPresented: $confirmClear,
            titleVisibility: .visible
        ) {
            Button(L("history.clear_all"), role: .destructive) {
                undoHideTask?.cancel()
                undoEntries.removeAll()
                store.clear()
            }
            Button(L("alert.cancel"), role: .cancel) {}
        } message: {
            Text(L("history.clear_confirm_message"))
        }
    }

    private func scheduleUndoableDelete(_ entry: HistoryEntry) {
        scheduleUndoableDelete([entry])
    }

    private func scheduleUndoableDelete(_ entries: [HistoryEntry]) {
        guard !entries.isEmpty else { return }
        let removedIDs = Set(entries.map(\.id))
        selectedEntryIDs.subtract(removedIDs)
        if let selectedEntryID, removedIDs.contains(selectedEntryID) {
            self.selectedEntryID = selectedEntryIDs.first
        }
        for entry in entries {
            store.scheduleDelete(entry, undoWindowSeconds: 5.0)
        }
        undoHideTask?.cancel()
        let existingIDs = Set(undoEntries.map(\.id))
        let merged = undoEntries + entries.filter { !existingIDs.contains($0.id) }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            undoEntries = merged
        }
        let batchIDs = Set(merged.map(\.id))
        undoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                if Set(undoEntries.map(\.id)) == batchIDs {
                    undoEntries.removeAll()
                }
            }
        }
    }

    private var emptyStateView: some View {
        let isSearching = !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let iconName: String = if isSearching {
            "magnifyingglass"
        } else {
            switch selectedFilter {
            case .favorites: "star"
            case .videos: "video.slash"
            default: "photo.on.rectangle.angled"
            }
        }
        let titleKey: String = if isSearching {
            "history.empty_search_title"
        } else {
            switch selectedFilter {
            case .favorites: "history.empty_favorites_title"
            case .videos: "history.empty_videos_title"
            default: "history.empty_title"
            }
        }
        let subtitleKey: String = if isSearching {
            "history.empty_search_subtitle"
        } else {
            switch selectedFilter {
            case .favorites: "history.empty_favorites_subtitle"
            case .videos: "history.empty_videos_subtitle"
            default: "history.empty_subtitle"
            }
        }
        return VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(StudioStyle.highlight.opacity(0.12))
                    .frame(width: 64, height: 64)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(StudioStyle.highlight.opacity(0.3), lineWidth: 1)
                    )
                Image(systemName: iconName)
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(StudioStyle.highlight)
            }

            Text(L(titleKey))
                .font(.title3.weight(.semibold))
            Text(L(subtitleKey))
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            if isSearching {
                GlassButton(title: L("history.clear_search"), icon: "xmark.circle") {
                    searchText = ""
                }
                .padding(.top, 4)
            } else if selectedFilter != .favorites {
                let video = selectedFilter == .videos
                let settings = AppSettings.shared
                let shortcut = video ? nil : settings.captureShortcut
                let title = L(video ? "menu.record_screen" : "menu.capture_area")
                GlassButton(title: title + (shortcut.map { "  " + $0.displayString } ?? ""),
                            icon: video ? "record.circle" : "crop") {
                    if video {
                        AppWindowManager.shared.startScreenRecording()
                    } else {
                        AppWindowManager.shared.startAreaCapture()
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Header Bar

    private func filterCapsule(
        allCount: Int,
        favoritesCount: Int,
        photosCount: Int,
        videosCount: Int,
        compact: Bool
    ) -> some View {
        HStack(spacing: compact ? 2 : 3) {
            ForEach(HistoryFilter.allCases) { filter in
                let isSelected = selectedFilter == filter
                let filterCount: Int = switch filter {
                case .all: allCount
                case .favorites: favoritesCount
                case .photos: photosCount
                case .videos: videosCount
                }
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.76)) {
                        selectedFilter = filter
                    }
                } label: {
                    HStack(spacing: compact ? 4 : 5) {
                        Image(systemName: filter.icon)
                            .font(.system(size: 11, weight: .semibold))
                        if !compact {
                            Text(filter.title)
                                .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize()
                        }
                        Text("\(filterCount)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                Capsule()
                                    .fill(isSelected ? StudioStyle.highlight.opacity(0.16) : StudioStyle.field)
                            )
                    }
                    .foregroundColor(isSelected ? StudioStyle.highlight : .secondary)
                    .padding(.horizontal, compact ? 8 : 9)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(StudioStyle.selection)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(filter.title)
                .accessibilityLabel("\(filter.title) (\(filterCount))")
            }
        }
        .padding(4)
        .background(StudioStyle.panel, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07)))
        .fixedSize()
    }

    private func clearOrDeleteAction(visible: [HistoryEntry]) {
        if selectedEntryIDs.count > 1 {
            deleteSelectedEntries(in: visible)
        } else {
            confirmClear = true
        }
    }

    private func headerBar(allCount: Int, favoritesCount: Int, photosCount: Int, videosCount: Int, visible: [HistoryEntry]) -> some View {
        let deleteTitle = selectedEntryIDs.count > 1 ? "\(L("history.delete_button")) (\(selectedEntryIDs.count))" : L("history.clear_all")
        let storageText = totalStorageBytes > 0
            ? ByteCountFormatter.string(fromByteCount: totalStorageBytes, countStyle: .file)
            : nil

        let deleteButton = GlassButton(title: deleteTitle, icon: "trash", role: .destructive) {
            clearOrDeleteAction(visible: visible)
        }
        .disabled(store.entries.isEmpty)
        .fixedSize()

        func row<Actions: View>(compact: Bool, @ViewBuilder actions: () -> Actions) -> some View {
            HStack(spacing: 8) {
                Spacer().frame(width: 68)
                filterCapsule(allCount: allCount, favoritesCount: favoritesCount,
                              photosCount: photosCount, videosCount: videosCount, compact: compact)
                Spacer(minLength: 6)
                searchField
                actions()
            }
        }

        // Проверяем строку целиком, чтобы фильтры и действия не занимали одно и то же место.
        return ViewThatFits(in: .horizontal) {
            row(compact: false) {
                if let storageText { storageBadge(storageText) }
                deleteButton
            }
            if let storageText {
                row(compact: true) {
                    storageBadge(storageText)
                    deleteButton
                }
            }
            row(compact: true) { deleteButton }
            row(compact: true) { compactDeleteButton(title: deleteTitle, visible: visible) }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .frame(height: 54)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L("history.search_placeholder"), text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isSearchFocused)
                .frame(maxWidth: .infinity)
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
        .frame(width: 180)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
        )
    }

    private func storageBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill(StudioStyle.panel))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
            .fixedSize()
    }

    private func compactDeleteButton(title: String, visible: [HistoryEntry]) -> some View {
        Button {
            clearOrDeleteAction(visible: visible)
        } label: {
            Image(systemName: "trash")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(store.entries.isEmpty ? Color.secondary.opacity(0.5) : Color.red)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.red.opacity(0.10)))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.red.opacity(0.18), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .disabled(store.entries.isEmpty)
        .help(title)
        .accessibilityLabel(title)
        .fixedSize()
    }
}
