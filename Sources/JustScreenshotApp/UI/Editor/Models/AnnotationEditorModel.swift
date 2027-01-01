import SwiftUI
import AppKit
import Observation

/// Наблюдаемая модель состояния редактора: элементы, единый стек undo/redo, фон, кадрирование
@Observable
@MainActor
public final class AnnotationEditorModel {
    public let capturedItem: CapturedItem
    public var currentBaseImage: NSImage
    public internal(set) var imageRevision: Int = 0

    public var items: [AnnotationItem] = []
    public var selectedItemID: UUID? = nil
    public var cropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    public internal(set) var appliedCropRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    public private(set) var nextCounterNumber: Int = 1

    public var isCropped: Bool {
        Self.isSubRect(appliedCropRect)
    }

    public var selectedTool: AnnotationTool = EditorPreferences.tool {
        didSet {
            // Не затираем активный инструмент рисования при переходе к выбору или обрезке
            if selectedTool != .select && selectedTool != .crop {
                EditorPreferences.tool = selectedTool
            }
            if selectedTool == .crop {
                cropRect = appliedCropRect
            }
        }
    }
    public var selectedColor: Color = EditorPreferences.color {
        didSet { EditorPreferences.color = selectedColor }
    }
    public var lineWidth: CGFloat = EditorPreferences.lineWidth {
        didSet { schedulePreferencesSync() }
    }
    public var fontSize: CGFloat = EditorPreferences.fontSize {
        didSet { schedulePreferencesSync() }
    }
    public var textInputString: String = ""
    /// Запрос фокуса на поле текста в selected bar после создания/даблклика
    public var shouldFocusTextEditor: Bool = false

    public var showBackdrop: Bool = EditorPreferences.showBackdrop {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.showBackdrop = showBackdrop
            markModified()
        }
    }
    public var backdropPreset: BackdropPreset = EditorPreferences.backdropPreset {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.backdropPreset = backdropPreset
            markModified()
        }
    }
    public var backdropPadding: CGFloat = EditorPreferences.backdropPadding {
        didSet {
            guard !isRestoringState else { return }
            schedulePreferencesSync()
            markModified()
        }
    }
    public var backdropCornerRadius: CGFloat = EditorPreferences.backdropCornerRadius {
        didSet {
            guard !isRestoringState else { return }
            schedulePreferencesSync()
            markModified()
        }
    }
    public var backdropShadowRadius: CGFloat = EditorPreferences.backdropShadowRadius {
        didSet {
            guard !isRestoringState else { return }
            schedulePreferencesSync()
            markModified()
        }
    }
    public var addShadow: Bool = EditorPreferences.addShadow {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.addShadow = addShadow
            markModified()
        }
    }
    public var showWindowFrame: Bool = EditorPreferences.showWindowFrame {
        didSet {
            guard !isRestoringState else { return }
            EditorPreferences.showWindowFrame = showWindowFrame
            markModified()
        }
    }

    public private(set) var canUndo: Bool = false
    public private(set) var canRedo: Bool = false

    struct HistorySnapshot {
        let image: NSImage?
        let imageRevision: Int?
        let appliedCropRect: CGRect
        let appliedCropPointOffset: CGPoint?
        let items: [AnnotationItem]
        let nextCounterNumber: Int
    }

    public internal(set) var appliedCropPointOffset: CGPoint = .zero

    @ObservationIgnored var historyUndoStack: [HistorySnapshot] = []
    @ObservationIgnored var historyRedoStack: [HistorySnapshot] = []
    @ObservationIgnored var gestureBaseline: HistorySnapshot?
    @ObservationIgnored private nonisolated(unsafe) var liveEditFinalizeTask: Task<Void, Never>?
    @ObservationIgnored private nonisolated(unsafe) var prefSyncTask: Task<Void, Never>?

    @ObservationIgnored public private(set) var hasUnsavedChanges: Bool = false
    @ObservationIgnored private var initialLoaded = false
    @ObservationIgnored private var isRestoringState = false

    public var selectedItemIndex: Int? {
        guard let id = selectedItemID else { return nil }
        return items.firstIndex(where: { $0.id == id })
    }

    public var selectedItem: AnnotationItem? {
        guard let idx = selectedItemIndex else { return nil }
        return items[idx]
    }

    public init(capturedItem: CapturedItem, restoredState: AnnotationEditorState? = nil) {
        self.capturedItem = capturedItem
        self.currentBaseImage = capturedItem.image
        self.textInputString = L("editor.default_note_text")
        if let state = restoredState {
            isRestoringState = true
            defer { isRestoringState = false }
            let restoredItems = state.items.compactMap { $0.toAnnotationItem() }
            self.items = restoredItems
            let maxCounter = restoredItems.filter { $0.tool == .counter }.map(\.counterNumber).max() ?? 0
            self.nextCounterNumber = max(1, state.nextCounterNumber, maxCounter + 1)
            self.showBackdrop = state.showBackdrop
            self.backdropPreset = BackdropPreset.from(storageKey: state.backdropPresetKey) ?? EditorPreferences.backdropPreset
            self.backdropPadding = state.backdropPadding
            self.backdropCornerRadius = state.backdropCornerRadius
            self.backdropShadowRadius = state.backdropShadowRadius
            self.addShadow = state.addShadow
            self.showWindowFrame = state.showWindowFrame
            if let savedCrop = state.appliedCropRect,
               Self.isSubRect(savedCrop),
               let result = Self.cropImage(capturedItem.image, toNormalizedRect: savedCrop) {
                self.currentBaseImage = result.image
                self.appliedCropRect = savedCrop
                self.appliedCropPointOffset = result.pointOffset
            }
            self.historyUndoStack = Self.decodeHistoryStack(state.undoStack)
            self.historyRedoStack = Self.decodeHistoryStack(state.redoStack)
            updateUndoRedoAvailability()
        }
    }

    public func exportEditorState() -> AnnotationEditorState {
        AnnotationEditorState(
            items: items.map(SavedAnnotationItem.init(from:)),
            nextCounterNumber: nextCounterNumber,
            showBackdrop: showBackdrop,
            backdropPresetKey: backdropPreset.storageKey,
            backdropPadding: backdropPadding,
            backdropCornerRadius: backdropCornerRadius,
            backdropShadowRadius: backdropShadowRadius,
            addShadow: addShadow,
            showWindowFrame: showWindowFrame,
            sourcePointSize: capturedItem.image.size,
            appliedCropRect: isCropped ? appliedCropRect : nil,
            undoStack: Self.encodeHistoryStack(historyUndoStack),
            redoStack: Self.encodeHistoryStack(historyRedoStack)
        )
    }

    private static func decodeHistoryStack(_ saved: [SavedHistorySnapshot]?) -> [HistorySnapshot] {
        guard let saved else { return [] }
        return saved.suffix(100).map { snap in
            HistorySnapshot(
                image: nil,
                imageRevision: nil,
                appliedCropRect: snap.appliedCropRect,
                appliedCropPointOffset: nil,
                items: snap.items.compactMap { $0.toAnnotationItem() },
                nextCounterNumber: max(1, snap.nextCounterNumber)
            )
        }
    }

    private static func encodeHistoryStack(_ stack: [HistorySnapshot]) -> [SavedHistorySnapshot]? {
        guard !stack.isEmpty else { return nil }
        return stack.map { snap in
            SavedHistorySnapshot(
                appliedCropRect: snap.appliedCropRect,
                items: snap.items.map(SavedAnnotationItem.init(from:)),
                nextCounterNumber: snap.nextCounterNumber
            )
        }
    }

    static func rectsAlmostEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 0.0005) -> Bool {
        abs(a.origin.x - b.origin.x) <= tolerance
            && abs(a.origin.y - b.origin.y) <= tolerance
            && abs(a.width - b.width) <= tolerance
            && abs(a.height - b.height) <= tolerance
    }

    static func shiftedItems(_ items: [AnnotationItem], dx: CGFloat, dy: CGFloat) -> [AnnotationItem] {
        items.map { item in
            var copy = item
            copy.startPoint.x += dx
            copy.startPoint.y += dy
            copy.endPoint.x += dx
            copy.endPoint.y += dy
            if !copy.points.isEmpty {
                copy.points = copy.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
            }
            return copy
        }
    }

    deinit {
        liveEditFinalizeTask?.cancel()
        prefSyncTask?.cancel()
    }

    public func markSaved() {
        hasUnsavedChanges = false
    }

    public func markModified() {
        if initialLoaded {
            hasUnsavedChanges = true
        }
    }

    public func finishInitialLoading() {
        initialLoaded = true
        hasUnsavedChanges = false
    }

    public func flushPendingEdits() {
        liveEditFinalizeTask?.cancel()
        liveEditFinalizeTask = nil
        endGestureEdit()

        if let task = prefSyncTask {
            task.cancel()
            prefSyncTask = nil
            syncNumericPreferences()
        }
    }

    public func cleanup() {
        flushPendingEdits()
    }

    private func schedulePreferencesSync() {
        prefSyncTask?.cancel()
        prefSyncTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled, let self else { return }
            self.prefSyncTask = nil
            self.syncNumericPreferences()
        }
    }

    private func syncNumericPreferences() {
        EditorPreferences.lineWidth = lineWidth
        EditorPreferences.fontSize = fontSize
        EditorPreferences.backdropPadding = backdropPadding
        EditorPreferences.backdropCornerRadius = backdropCornerRadius
        EditorPreferences.backdropShadowRadius = backdropShadowRadius
    }

    // MARK: - Selection / tools

    public func selectTool(_ tool: AnnotationTool) {
        flushPendingGestureIfDifferent()
        selectedTool = tool
        if tool != .select {
            selectedItemID = nil
        }
    }

    public func selectItem(id: UUID?) {
        if selectedItemID != id {
            flushPendingGestureIfDifferent()
        }
        selectedItemID = id
        if id != nil {
            selectedTool = .select
        }
    }

    public func requestTextFocus() {
        shouldFocusTextEditor = true
    }

    public func consumeTextFocusRequest() {
        shouldFocusTextEditor = false
    }

    // MARK: - Unified Chronological Undo & Redo

    func captureSnapshot() -> HistorySnapshot {
        // Не удерживаем копии Retina-битмапов в стеке Undo/Redo: restoreSnapshot детерминированно
        // пересчитывает кроп из capturedItem.image и монотонно увеличивает imageRevision (исключая коллизии кэша размытия).
        HistorySnapshot(
            image: nil,
            imageRevision: nil,
            appliedCropRect: appliedCropRect,
            appliedCropPointOffset: nil,
            items: items,
            nextCounterNumber: nextCounterNumber
        )
    }

    func pushUndoSnapshot(_ snapshot: HistorySnapshot) {
        historyUndoStack.append(snapshot)
        if historyUndoStack.count > 100 {
            historyUndoStack.removeFirst()
        }
        historyRedoStack.removeAll()
        updateUndoRedoAvailability()
    }

    func restoreSnapshot(_ snap: HistorySnapshot) {
        let previousSelection = selectedItemID
        let imageChanged: Bool

        if let snapImage = snap.image, let snapRev = snap.imageRevision, let snapOffset = snap.appliedCropPointOffset {
            imageChanged = snapImage !== currentBaseImage || snapRev != imageRevision
            currentBaseImage = snapImage
            imageRevision = snapRev
            appliedCropRect = snap.appliedCropRect
            appliedCropPointOffset = snapOffset
        } else {
            let cropChanged = !Self.rectsAlmostEqual(snap.appliedCropRect, appliedCropRect)
            imageChanged = cropChanged
            if cropChanged {
                if Self.isSubRect(snap.appliedCropRect),
                   let cropped = Self.cropImage(capturedItem.image, toNormalizedRect: snap.appliedCropRect) {
                    currentBaseImage = cropped.image
                    appliedCropRect = snap.appliedCropRect
                    appliedCropPointOffset = cropped.pointOffset
                } else {
                    currentBaseImage = capturedItem.image
                    appliedCropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
                    appliedCropPointOffset = .zero
                }
                imageRevision += 1
            }
        }

        items = snap.items
        nextCounterNumber = snap.nextCounterNumber
        if imageChanged {
            cropRect = appliedCropRect
            selectedItemID = nil
        } else if let previousSelection, snap.items.contains(where: { $0.id == previousSelection }) {
            selectedItemID = previousSelection
        } else {
            selectedItemID = nil
        }
        markModified()
        updateUndoRedoAvailability()
    }

    /// Начало жеста: сохраняем единый снимок перед drag/resize/slider
    public func beginGestureEdit() {
        if liveEditFinalizeTask != nil {
            flushPendingGestureIfDifferent()
        }
        guard gestureBaseline == nil else { return }
        gestureBaseline = captureSnapshot()
    }

    /// Конец жеста: если элементы изменились — фиксируем baseline в единый undo
    public func endGestureEdit() {
        guard let baseline = gestureBaseline else { return }
        gestureBaseline = nil
        guard baseline.items != items else { return }
        pushUndoSnapshot(baseline)
        markModified()
    }

    /// Точечное изменение элементов с сохранением единого undo-снимка
    public func commitItemsMutation(_ mutate: (inout [AnnotationItem]) -> Void) {
        flushPendingGestureIfDifferent()
        let baseline = captureSnapshot()
        var next = items
        mutate(&next)
        guard next != baseline.items else { return }
        pushUndoSnapshot(baseline)
        items = next
        markModified()
    }

    func flushPendingGestureIfDifferent() {
        liveEditFinalizeTask?.cancel()
        liveEditFinalizeTask = nil
        if gestureBaseline != nil {
            endGestureEdit()
        }
    }

    public func updateSelected(_ mutate: (inout AnnotationItem) -> Void) {
        guard let idx = selectedItemIndex else { return }
        commitItemsMutation { list in
            mutate(&list[idx])
        }
    }

    /// Непрерывное изменение (слайдер): один undo-сэмпл на жест с debounce
    public func liveUpdateSelected(_ mutate: (inout AnnotationItem) -> Void) {
        beginGestureEdit()
        guard let idx = selectedItemIndex else { return }
        mutate(&items[idx])
        markModified()
        liveEditFinalizeTask?.cancel()
        liveEditFinalizeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            self?.endGestureEdit()
        }
    }

    public func undo() {
        flushPendingGestureIfDifferent()
        guard let prev = historyUndoStack.popLast() else { return }
        historyRedoStack.append(captureSnapshot())
        restoreSnapshot(prev)
    }

    public func redo() {
        flushPendingGestureIfDifferent()
        guard let next = historyRedoStack.popLast() else { return }
        historyUndoStack.append(captureSnapshot())
        restoreSnapshot(next)
    }

    func updateUndoRedoAvailability() {
        canUndo = !historyUndoStack.isEmpty
        canRedo = !historyRedoStack.isEmpty
    }


    // MARK: - Convenience mutations

    /// Добавляет элемент и при выборе переключает инструмент на указатель (.select).
    public func appendItem(_ item: AnnotationItem, select: Bool = true, focusText: Bool = false) {
        commitItemsMutation { $0.append(item) }
        if item.tool == .counter {
            nextCounterNumber = max(nextCounterNumber + 1, item.counterNumber + 1)
        }
        if select {
            selectItem(id: item.id)
        }
        if focusText {
            requestTextFocus()
        }
    }

    public func deleteSelected() {
        guard let id = selectedItemID else { return }
        commitItemsMutation { list in
            list.removeAll { $0.id == id }
        }
        selectedItemID = nil
    }

    public func duplicateSelected() {
        guard let idx = selectedItemIndex else { return }
        let o = items[idx]
        let nextCounter = o.tool == .counter ? nextCounterNumber : o.counterNumber
        let copy = AnnotationItem(
            tool: o.tool,
            startPoint: CGPoint(x: o.startPoint.x + 24, y: o.startPoint.y + 24),
            endPoint: CGPoint(x: o.endPoint.x + 24, y: o.endPoint.y + 24),
            color: o.color,
            lineWidth: o.lineWidth,
            text: o.text,
            counterNumber: nextCounter,
            fontSize: o.fontSize,
            rotationAngle: o.rotationAngle,
            scaleFactor: o.scaleFactor,
            curveOffset: o.curveOffset,
            points: o.points.map { CGPoint(x: $0.x + 24, y: $0.y + 24) }
        )
        appendItem(copy, select: true, focusText: copy.tool == .text)
    }

    // MARK: - Экспорт

    public func renderFinalImage() -> NSImage {
        flushPendingEdits()
        return AnnotationRenderer.render(
            baseImage: currentBaseImage,
            items: items,
            backdrop: showBackdrop ? backdropPreset : nil,
            padding: backdropPadding,
            cornerRadius: backdropCornerRadius,
            shadowRadius: backdropShadowRadius,
            shadow: addShadow,
            showWindowFrame: showWindowFrame,
            imageID: capturedItem.id,
            revision: imageRevision
        )
    }
}
