import SwiftUI
import AppKit
import UniformTypeIdentifiers
import Quartz

extension HistoryWindowView {
    var emptyStateView: some View {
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

    func filterCapsule(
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

    func clearOrDeleteAction(visible: [HistoryEntry]) {
        if selectedEntryIDs.count > 1 {
            deleteSelectedEntries(in: visible)
        } else {
            confirmClear = true
        }
    }

    func headerBar(allCount: Int, favoritesCount: Int, photosCount: Int, videosCount: Int, visible: [HistoryEntry]) -> some View {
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

    func storageBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Capsule().fill(StudioStyle.panel))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
            .fixedSize()
    }

    func compactDeleteButton(title: String, visible: [HistoryEntry]) -> some View {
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
