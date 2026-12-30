import SwiftUI

/// Общие цвета панелей редакторов и плавающих окон. В экспорт изображения не входят.
enum StudioStyle {
    static let accent = Color(red: 0.36, green: 0.30, blue: 0.85)
    static let action = LinearGradient(
        colors: [Color(red: 0.40, green: 0.34, blue: 0.90), accent],
        startPoint: .top, endPoint: .bottom
    )
    static let recording = LinearGradient(
        colors: [Color(red: 0.93, green: 0.26, blue: 0.33), Color(red: 0.80, green: 0.12, blue: 0.22)],
        startPoint: .top, endPoint: .bottom
    )
    static let success = adaptive(light: 0x087044, dark: 0x5cdea3)
    static let warning = adaptive(light: 0x994600, dark: 0xffb355)
    static let panel = adaptive(light: 0xfafafd, dark: 0x24252c)
    static let inset = adaptive(light: 0xf1f2f7, dark: 0x1d1e25)
    static let highlight = adaptive(light: 0x503bc4, dark: 0xc1baff)
    static let selection = adaptive(light: 0xe6e2ff, dark: 0x403963)
    static let workspaceBackground = adaptive(light: 0xe8eaf1, dark: 0x15161b)
    static let field = Color.primary.opacity(0.065)

    private static let dotTileImage: Image = {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            NSColor.white.setFill()
            NSBezierPath(ovalIn: NSRect(x: 9, y: 9, width: 1.5, height: 1.5)).fill()
            return true
        }
        img.isTemplate = true
        return Image(nsImage: img).renderingMode(.template)
    }()

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    struct Workspace: View {
        @Environment(\.colorSchemeContrast) private var contrast
        var body: some View {
            workspaceBackground
                .overlay {
                    if contrast == .standard {
                        dotTileImage
                            .resizable(resizingMode: .tile)
                            .foregroundStyle(.primary.opacity(0.11))
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    struct FloatingPanel<S: InsettableShape>: View {
        let shape: S
        var body: some View {
            shape.fill(.regularMaterial)
                .overlay(shape.fill(panel.opacity(0.78)))
                .overlay(shape.strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.24), .primary.opacity(0.09)],
                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        }
    }
}
