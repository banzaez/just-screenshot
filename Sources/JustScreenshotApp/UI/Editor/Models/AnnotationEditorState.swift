import AppKit
import CoreGraphics
import Foundation
import SwiftUI

/// Сериализуемый цвет в sRGB (RGBA 0...1)
public struct SavedRGBA: Codable, Sendable, Equatable {
    public var r: Double
    public var g: Double
    public var b: Double
    public var a: Double

    public init(r: Double, g: Double, b: Double, a: Double) {
        self.r = r
        self.g = g
        self.b = b
        self.a = a
    }

    public init(color: Color) {
        let ns = NSColor(color)
        guard let converted = ns.usingColorSpace(.sRGB) ?? ns.usingColorSpace(.deviceRGB) else {
            self.r = 1
            self.g = 0
            self.b = 0
            self.a = 1
            return
        }
        var red: CGFloat = 1, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 1
        converted.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        self.r = Double(red)
        self.g = Double(green)
        self.b = Double(blue)
        self.a = Double(alpha)
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// Сериализуемый элемент аннотации для sidecar-файла `.edits.json`
public struct SavedAnnotationItem: Codable, Sendable, Equatable {
    public let id: UUID
    public let toolKey: String
    public let startPoint: CGPoint
    public let endPoint: CGPoint
    public let color: SavedRGBA
    public let lineWidth: CGFloat
    public let text: String
    public let counterNumber: Int
    public let fontSize: CGFloat
    public let rotationAngle: Double
    public let scaleFactor: Double
    public let curveOffset: CGFloat
    public let points: [CGPoint]?

    public init(from item: AnnotationItem) {
        self.id = item.id
        self.toolKey = item.tool.storageKey
        self.startPoint = item.startPoint
        self.endPoint = item.endPoint
        self.color = SavedRGBA(color: item.color)
        self.lineWidth = item.lineWidth
        self.text = item.text
        self.counterNumber = item.counterNumber
        self.fontSize = item.fontSize
        self.rotationAngle = item.rotationAngle
        self.scaleFactor = item.scaleFactor
        self.curveOffset = item.curveOffset
        self.points = item.points.isEmpty ? nil : item.points
    }

    public func toAnnotationItem() -> AnnotationItem? {
        guard let tool = AnnotationTool.from(storageKey: toolKey) else { return nil }
        return AnnotationItem(
            id: id,
            tool: tool,
            startPoint: startPoint,
            endPoint: endPoint,
            color: color.swiftUIColor,
            lineWidth: lineWidth,
            text: text,
            counterNumber: counterNumber,
            fontSize: fontSize,
            rotationAngle: rotationAngle,
            scaleFactor: scaleFactor,
            curveOffset: curveOffset,
            points: points ?? []
        )
    }
}

/// Сериализуемый снимок истории Undo/Redo для сохранения в `.edits.json`
public struct SavedHistorySnapshot: Codable, Sendable, Equatable {
    public var appliedCropRect: CGRect
    public var items: [SavedAnnotationItem]
    public var nextCounterNumber: Int

    public init(
        appliedCropRect: CGRect,
        items: [SavedAnnotationItem],
        nextCounterNumber: Int
    ) {
        self.appliedCropRect = appliedCropRect
        self.items = items
        self.nextCounterNumber = nextCounterNumber
    }
}

/// Неразрушающее состояние редактора скриншотов (`.edits.json`)
public struct AnnotationEditorState: Codable, Sendable, Equatable {
    public var version: Int
    public var items: [SavedAnnotationItem]
    public var nextCounterNumber: Int
    public var showBackdrop: Bool
    public var backdropPresetKey: String
    public var backdropPadding: CGFloat
    public var backdropCornerRadius: CGFloat
    public var backdropShadowRadius: CGFloat
    public var addShadow: Bool
    public var showWindowFrame: Bool
    public var sourcePointSize: CGSize
    public var appliedCropRect: CGRect?
    public var undoStack: [SavedHistorySnapshot]?
    public var redoStack: [SavedHistorySnapshot]?

    public init(
        version: Int = 1,
        items: [SavedAnnotationItem],
        nextCounterNumber: Int,
        showBackdrop: Bool,
        backdropPresetKey: String,
        backdropPadding: CGFloat,
        backdropCornerRadius: CGFloat,
        backdropShadowRadius: CGFloat,
        addShadow: Bool,
        showWindowFrame: Bool,
        sourcePointSize: CGSize,
        appliedCropRect: CGRect? = nil,
        undoStack: [SavedHistorySnapshot]? = nil,
        redoStack: [SavedHistorySnapshot]? = nil
    ) {
        self.version = version
        self.items = items
        self.nextCounterNumber = nextCounterNumber
        self.showBackdrop = showBackdrop
        self.backdropPresetKey = backdropPresetKey
        self.backdropPadding = backdropPadding
        self.backdropCornerRadius = backdropCornerRadius
        self.backdropShadowRadius = backdropShadowRadius
        self.addShadow = addShadow
        self.showWindowFrame = showWindowFrame
        self.sourcePointSize = sourcePointSize
        self.appliedCropRect = appliedCropRect
        self.undoStack = undoStack
        self.redoStack = redoStack
    }
}

/// Хранилище companion-файлов неразрушающего редактирования скриншотов (`.source.png` и `.edits.json`)
public enum AnnotationEditorStateStore {
    public static func companionEditsURL(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("edits.json")
    }

    public static func companionSourceURL(for imageURL: URL) -> URL {
        imageURL.deletingPathExtension().appendingPathExtension("source.png")
    }

    public static func loadState(forImageURL imageURL: URL) -> AnnotationEditorState? {
        let url = companionEditsURL(for: imageURL)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(AnnotationEditorState.self, from: data)
        } catch {
            AppLogger.history.error("Failed to load annotation editor state \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }
}
