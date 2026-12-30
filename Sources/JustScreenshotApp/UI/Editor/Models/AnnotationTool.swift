import SwiftUI

/// Инструменты аннотаций Just Screenshot
public enum AnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case select = "Выбор / Перемещение"
    case crop = "Обрезка"
    case arrow = "Стрелка"
    case curvedArrow = "Изогнутая стрелка"
    case line = "Линия"
    case rectangle = "Прямоугольник"
    case roundedRect = "Скругленный"
    case ellipse = "Овал"
    case pen = "Карандаш"
    case text = "Текст"
    case counter = "Счетчик (1-2-3)"
    case blur = "Размытие"
    case spotlight = "Фокус / Прожектор"
    case highlighter = "Маркер"
    case magnifier = "Лупа"
    
    public var id: String { rawValue }
    
    /// Стабильный ключ для UserDefaults (не зависит от локализованного rawValue)
    public var storageKey: String {
        switch self {
        case .select: return "select"
        case .crop: return "crop"
        case .arrow: return "arrow"
        case .curvedArrow: return "curvedArrow"
        case .line: return "line"
        case .rectangle: return "rectangle"
        case .roundedRect: return "roundedRect"
        case .ellipse: return "ellipse"
        case .pen: return "pen"
        case .text: return "text"
        case .counter: return "counter"
        case .blur: return "blur"
        case .spotlight: return "spotlight"
        case .highlighter: return "highlighter"
        case .magnifier: return "magnifier"
        }
    }
    
    public static func from(storageKey: String) -> AnnotationTool? {
        allCases.first { $0.storageKey == storageKey }
    }
    
    /// Группы для тулбара
    public static let selectGroup: [AnnotationTool] = [.select, .crop]
    public static let shapesGroup: [AnnotationTool] = [.arrow, .curvedArrow, .line, .rectangle, .roundedRect, .ellipse]
    public static let annotateGroup: [AnnotationTool] = [.pen, .text, .counter, .highlighter]
    public static let redactGroup: [AnnotationTool] = [.blur, .spotlight, .magnifier]
    
    public var iconName: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .arrow: return "arrow.up.right"
        case .curvedArrow: return "arrow.turn.up.right"
        case .line: return "line.diagonal"
        case .rectangle: return "square"
        case .roundedRect: return "square.dashed"
        case .ellipse: return "circle"
        case .pen: return "scribble.variable"
        case .text: return "textformat"
        case .counter: return "1.circle.fill"
        case .blur: return "checkerboard.rectangle"
        case .spotlight: return "scope"
        case .highlighter: return "highlighter"
        case .magnifier: return "plus.magnifyingglass"
        }
    }
    
    @MainActor
    public var localizedTitle: String {
        switch self {
        case .select: return L("editor.tool.select")
        case .crop: return L("editor.tool.crop")
        case .arrow: return L("editor.tool.arrow")
        case .curvedArrow: return L("editor.tool.curved_arrow")
        case .line: return L("editor.tool.line")
        case .rectangle: return L("editor.tool.rectangle")
        case .roundedRect: return L("editor.tool.rounded_rect")
        case .ellipse: return L("editor.tool.ellipse")
        case .pen: return L("editor.tool.pen")
        case .text: return L("editor.tool.text")
        case .counter: return L("editor.tool.counter")
        case .blur: return L("editor.tool.blur")
        case .spotlight: return L("editor.tool.spotlight")
        case .highlighter: return L("editor.tool.highlighter")
        case .magnifier: return L("editor.tool.magnifier")
        }
    }
}
