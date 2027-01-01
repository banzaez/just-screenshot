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

    var store = HistoryStore.shared

    public let onEdit: (HistoryEntry) -> Void
    public let onPin: (HistoryEntry) -> Void
    public let onCopy: (HistoryEntry) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State var selectedFilter: HistoryFilter = .all
    @State var searchText: String = ""
    @State var confirmClear = false
    @State var selectedEntryID: UUID?
    @State var selectedEntryIDs: Set<UUID> = []
    @State private var undoEntries: [HistoryEntry] = []
    @State private var undoHideTask: Task<Void, Never>?
    @State private var showCopiedToast = false
    @State private var copiedToastTask: Task<Void, Never>?
    @State private var searchDebounceTask: Task<Void, Never>?
    @State var totalStorageBytes: Int64 = 0
    @State private var cachedSummary: (all: Int, favorites: Int, photos: Int, videos: Int, visible: [HistoryEntry]) = (0, 0, 0, 0, [])
    @State private var cachedSections: [DateSection] = []
    @State private var gridColumnCount: Int = 3
    @FocusState var isSearchFocused: Bool
    @Namespace var filterNamespace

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

    func deleteSelectedEntries(in visible: [HistoryEntry]) {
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

    private func historyCard(for entry: HistoryEntry) -> some View {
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

    private func refreshDerivedData() {
        let summary = entriesSummary()
        cachedSummary = summary
        cachedSections = groupByDate(summary.visible)
    }

    public var body: some View {
        let summary = cachedSummary
        let sections = cachedSections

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
                                            historyCard(for: entry)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(18)
                    }
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        let innerWidth = max(0, width - 36)
                        gridColumnCount = max(1, Int((innerWidth + 14) / (250 + 14)))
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
                    Button("") { moveSelection(by: -gridColumnCount, in: summary.visible) }
                        .keyboardShortcut(.upArrow, modifiers: [])
                    Button("") { moveSelection(by: gridColumnCount, in: summary.visible) }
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
            refreshDerivedData()
        }
        .onChange(of: searchText) { _, newValue in
            selectedEntryID = nil
            selectedEntryIDs.removeAll()
            searchDebounceTask?.cancel()
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                refreshDerivedData()
            } else {
                searchDebounceTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    refreshDerivedData()
                }
            }
        }
        .onChange(of: store.entries) { _, _ in
            refreshDerivedData()
        }
        .onChange(of: LocalizationManager.shared.currentLanguage) { _, _ in
            refreshDerivedData()
        }
        .onAppear {
            store.pruneMissingFiles()
            refreshDerivedData()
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
            searchDebounceTask?.cancel()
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
}
