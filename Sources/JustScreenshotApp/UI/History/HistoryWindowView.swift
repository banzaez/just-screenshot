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

    private func entriesSummary() -> (all: Int, photos: Int, videos: Int, visible: [HistoryEntry]) {
        var photos = 0
        var videos = 0
        var visible: [HistoryEntry] = []
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let dateFormatter = Self.sharedDateFormatter(for: LocalizationManager.shared.currentLanguage.locale)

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
        let ids = Set(selectedEntryIDs.isEmpty ? (selectedEntryID.map { [$0] } ?? []) : Array(selectedEntryIDs))
        guard !ids.isEmpty else { return }
        let entriesToDelete = visible.filter { ids.contains($0.id) }
        if !entriesToDelete.isEmpty {
            scheduleUndoableDelete(entriesToDelete)
        } else {
            for id in ids {
                store.delete(id: id)
            }
        }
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
        .frame(minWidth: 720, minHeight: 460)
        .background(
            Group {
                Button("") { isSearchFocused = true }
                    .keyboardShortcut("f", modifiers: [.command])
                Button("") {
                    guard !isSearchFocused else { return }
                    selectedEntryIDs = Set(summary.visible.map(\.id))
                    if selectedEntryID == nil {
                        selectedEntryID = summary.visible.first?.id
                    }
                }
                .keyboardShortcut("a", modifiers: [.command])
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
                Button("") {
                    guard !isSearchFocused,
                          let id = selectedEntryID,
                          let entry = summary.visible.first(where: { $0.id == id }) else { return }
                    onCopy(entry)
                    triggerCopiedToast()
                }
                .keyboardShortcut("c", modifiers: [.command])
                Button("") {
                    guard !isSearchFocused else { return }
                    moveSelection(by: -1, in: summary.visible)
                }
                .keyboardShortcut(.leftArrow, modifiers: [])
                Button("") {
                    guard !isSearchFocused else { return }
                    moveSelection(by: 1, in: summary.visible)
                }
                .keyboardShortcut(.rightArrow, modifiers: [])
                Button("") {
                    guard !isSearchFocused else { return }
                    moveSelection(by: -3, in: summary.visible)
                }
                .keyboardShortcut(.upArrow, modifiers: [])
                Button("") {
                    guard !isSearchFocused else { return }
                    moveSelection(by: 3, in: summary.visible)
                }
                .keyboardShortcut(.downArrow, modifiers: [])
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
            copiedToastTask?.cancel()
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
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            undoEntries = entries
        }
        undoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                let currentIDs = Set(undoEntries.map(\.id))
                if currentIDs == removedIDs {
                    undoEntries.removeAll()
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
