import SwiftUI
import AppKit

/// Верхняя панель инструментов видеоредактора: аннотации, стили, обрезка, скорость, экспорт
public struct VideoEditorToolbarView: View {
    private static let playbackRatePresets: [(rate: Float, localizationKey: String)] = [
        (0.5, "video_editor.speed_05"),
        (1.0, "video_editor.speed_10"),
        (1.5, "video_editor.speed_15"),
        (2.0, "video_editor.speed_20"),
        (2.5, "video_editor.speed_25"),
        (3.0, "video_editor.speed_30"),
        (4.0, "video_editor.speed_40"),
        (8.0, "video_editor.speed_80"),
    ]
    @Bindable var model: VideoEditorModel
    var justCopied: Bool
    var onCopy: () -> Void
    var onExportMP4: () -> Void
    var onExportGIF: () -> Void
    var onExportWebP: () -> Void
    var onDelete: (() -> Void)?

    public init(
        model: VideoEditorModel,
        justCopied: Bool = false,
        onCopy: @escaping () -> Void = {},
        onExportMP4: @escaping () -> Void,
        onExportGIF: @escaping () -> Void,
        onExportWebP: @escaping () -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.model = model
        self.justCopied = justCopied
        self.onCopy = onCopy
        self.onExportMP4 = onExportMP4
        self.onExportGIF = onExportGIF
        self.onExportWebP = onExportWebP
        self.onDelete = onDelete
    }

    public var body: some View {
        toolbarContent
            .background(.ultraThinMaterial)
            .overlay(Divider(), alignment: .bottom)
    }

    private var toolbarSeparator: some View {
        Divider()
            .frame(height: 18)
            .padding(.horizontal, 2)
    }

    private var toolbarContent: some View {
        HStack(spacing: 8) {
            // Отступ слева под кнопки окна macOS ("светофор")
            Spacer()
                .frame(width: 68)

            // Обрезка кадра (Crop)
            Button {
                model.isCropping.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "crop")
                        .font(.system(size: 12, weight: .semibold))
                    Text(L("video_editor.crop"))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .foregroundStyle(model.isCropping ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(model.isCropping ? Color.accentColor : Color.white.opacity(0.08))
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L("video_editor.crop_help"))
            .accessibilityLabel(L("video_editor.crop_help"))

            // Размытие конфиденциальных данных (Blur / Redact) с выбором стиля и плотности
            HStack(spacing: 0) {
                Button {
                    model.addAnnotation(type: .blur)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L("video_editor.type_blur"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 4)
                    .frame(height: 30)
                    .foregroundStyle(model.hasBlurAnnotations ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .fixedSize()

                Menu {
                    Section(L("video_editor.blur_style_header")) {
                        ForEach(VideoBlurStyle.allCases) { style in
                            Button {
                                model.blurStyle = style
                            } label: {
                                HStack {
                                    Text(blurStyleTitle(style))
                                    if model.blurStyle == style {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    Section(L("video_editor.blur_intensity_header")) {
                        ForEach(VideoBlurIntensity.allCases) { intensity in
                            Button {
                                model.blurIntensity = intensity
                            } label: {
                                HStack {
                                    Text(blurIntensityTitle(intensity))
                                    if model.blurIntensity == intensity {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(model.hasBlurAnnotations ? Color.white.opacity(0.85) : Color.secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 30)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(model.hasBlurAnnotations ? Color.indigo.opacity(0.85) : Color.white.opacity(0.08))
            )
            .fixedSize()
            .help(L("video_editor.blur_help"))
            .accessibilityLabel(L("video_editor.blur_help"))

            toolbarSeparator

            // Умный зум на курсор (Smart Zoom / Camera Follow) с настройками
            HStack(spacing: 0) {
                Button {
                    model.isSmartZoomEnabled.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "camera.metering.matrix")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L("video_editor.smart_zoom"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                        if model.isSmartZoomEnabled {
                            Text(model.smartZoomScale.title)
                                .font(.system(size: 9, weight: .bold))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color.white.opacity(0.25))
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 4)
                    .frame(height: 30)
                    .foregroundStyle(model.isSmartZoomEnabled ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .fixedSize()

                Menu {
                    Toggle(L("video_editor.smart_zoom_enable"), isOn: $model.isSmartZoomEnabled)

                    Divider()

                    Section(L("video_editor.smart_zoom_scale_header")) {
                        ForEach(SmartZoomScale.allCases) { scale in
                            Button {
                                model.smartZoomScale = scale
                                if !model.isSmartZoomEnabled {
                                    model.isSmartZoomEnabled = true
                                }
                            } label: {
                                HStack {
                                    Text(scaleTitle(scale))
                                    if model.smartZoomScale == scale {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    Section(L("video_editor.smart_zoom_mode_header")) {
                        ForEach(SmartZoomMode.allCases) { mode in
                            Button {
                                model.smartZoomMode = mode
                                if !model.isSmartZoomEnabled {
                                    model.isSmartZoomEnabled = true
                                }
                            } label: {
                                HStack {
                                    Text(modeTitle(mode))
                                    if model.smartZoomMode == mode {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    Toggle(L("video_editor.smart_zoom_idle_zoomout"), isOn: $model.autoZoomOutOnIdle)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(model.isSmartZoomEnabled ? Color.white.opacity(0.85) : Color.secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 30)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(model.isSmartZoomEnabled ? Color.blue : Color.white.opacity(0.08))
            )
            .fixedSize()
            .help(L("video_editor.smart_zoom_help"))
            .accessibilityLabel(L("video_editor.smart_zoom_help"))

            // Постпроцессинг нажатых клавиш (Keystrokes HUD) с настройками
            HStack(spacing: 0) {
                Button {
                    model.isKeystrokesEnabled.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "keyboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L("video_editor.keystrokes"))
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 4)
                    .frame(height: 30)
                    .foregroundStyle((model.isKeystrokesEnabled || model.isTypingHighlightEnabled) ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .fixedSize()

                Menu {
                    Toggle(L("video_editor.keystrokes_enable"), isOn: $model.isKeystrokesEnabled)
                    Toggle(L("video_editor.keystrokes_typing_highlight"), isOn: $model.isTypingHighlightEnabled)

                    Divider()

                    Section(L("video_editor.keystrokes_filter_header")) {
                        ForEach(KeystrokeDisplayFilter.allCases) { filter in
                            Button {
                                model.keystrokeFilter = filter
                                if !model.isKeystrokesEnabled {
                                    model.isKeystrokesEnabled = true
                                }
                            } label: {
                                HStack {
                                    Text(keystrokeFilterTitle(filter))
                                    if model.keystrokeFilter == filter {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    Section(L("video_editor.keystrokes_position_header")) {
                        ForEach(KeystrokePosition.allCases) { position in
                            Button {
                                model.keystrokePosition = position
                                if !model.isKeystrokesEnabled {
                                    model.isKeystrokesEnabled = true
                                }
                            } label: {
                                HStack {
                                    Text(keystrokePositionTitle(position))
                                    if model.keystrokePosition == position {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }

                    Divider()

                    Section(L("video_editor.keystrokes_size_header")) {
                        ForEach(KeystrokeSize.allCases) { size in
                            Button {
                                model.keystrokeSize = size
                                if !model.isKeystrokesEnabled {
                                    model.isKeystrokesEnabled = true
                                }
                            } label: {
                                HStack {
                                    Text(keystrokeSizeTitle(size))
                                    if model.keystrokeSize == size {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle((model.isKeystrokesEnabled || model.isTypingHighlightEnabled) ? Color.white.opacity(0.85) : Color.secondary)
                        .padding(.horizontal, 6)
                        .frame(height: 30)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill((model.isKeystrokesEnabled || model.isTypingHighlightEnabled) ? Color.teal.opacity(0.85) : Color.white.opacity(0.08))
            )
            .fixedSize()
            .help(L("video_editor.keystrokes_help"))
            .accessibilityLabel(L("video_editor.keystrokes_help"))

            // Постпроцессинг подсветки кликов мыши (Click Ripples)
            Button {
                model.isClickHighlightsEnabled.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "cursorarrow.rays")
                        .font(.system(size: 12, weight: .semibold))
                    Text(L("video_editor.clicks"))
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .foregroundStyle(model.isClickHighlightsEnabled ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(model.isClickHighlightsEnabled ? Color.cyan.opacity(0.8) : Color.white.opacity(0.08))
                )
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help(L("video_editor.clicks_help"))
            .accessibilityLabel(L("video_editor.clicks_help"))

            toolbarSeparator

            // Скорость воспроизведения
            Menu {
                ForEach(Self.playbackRatePresets, id: \.rate) { preset in
                    Button {
                        model.setRate(preset.rate)
                    } label: {
                        if abs(model.playbackRate - preset.rate) < 0.01 {
                            Label(L(preset.localizationKey), systemImage: "checkmark")
                        } else {
                            Text(L(preset.localizationKey))
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "gauge.with.needle")
                        .font(.system(size: 11, weight: .medium))
                    Text(String(format: "%.1fx", model.playbackRate))
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .lineLimit(1)
                        .fixedSize()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9)
                .frame(height: 30)
                .foregroundStyle(abs(model.playbackRate - 1.0) > 0.01 ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(abs(model.playbackRate - 1.0) > 0.01 ? Color.accentColor.opacity(0.8) : Color.white.opacity(0.08))
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L("video_editor.speed_10"))

            Spacer(minLength: 16)

            // Группа управления, копирования и экспорта (Удалить | Копировать, WebP, GIF, Сохранить MP4)
            HStack(spacing: 8) {
                if let onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 34, height: 30)
                            .foregroundStyle(.red)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.red.opacity(0.14))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(Color.red.opacity(0.25), lineWidth: 0.8)
                                    )
                            )
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(L("history.delete_button"))
                    .accessibilityLabel(L("history.delete_button"))

                    Divider()
                        .frame(height: 18)
                }

                // Копировать видеофайл (с учетом правок) в буфер обмена
                Button(action: onCopy) {
                    Image(systemName: justCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 34, height: 30)
                        .foregroundStyle(.white)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(justCopied ? Color.green : Color.white.opacity(0.1))
                        )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(L("editor.copy"))
                .accessibilityLabel(L("editor.copy"))

                Button(action: onExportWebP) {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles.tv")
                            .font(.system(size: 11, weight: .semibold))
                        Text("WebP")
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .foregroundStyle(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(red: 0.1, green: 0.65, blue: 0.6))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(L("video_editor.export_webp_help"))
                .accessibilityLabel(L("video_editor.export_webp_help"))

                Button(action: onExportGIF) {
                    HStack(spacing: 5) {
                        Image(systemName: "photo.stack")
                            .font(.system(size: 11, weight: .semibold))
                        Text("GIF")
                            .font(.system(size: 11, weight: .bold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .foregroundStyle(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.purple.opacity(0.85))
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(L("video_editor.export_gif_help"))
                .accessibilityLabel(L("video_editor.export_gif_help"))

                Button(action: onExportMP4) {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.to.line")
                            .font(.system(size: 12, weight: .semibold))
                        Text(L("video_editor.save_mp4"))
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 30)
                    .foregroundStyle(.white)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.accentColor)
                    )
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help(L("video_editor.save_mp4_help"))
                .accessibilityLabel(L("video_editor.save_mp4_help"))
            }
            .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func scaleTitle(_ scale: SmartZoomScale) -> String {
        switch scale {
        case .subtle: return L("video_editor.smart_zoom_scale_subtle")
        case .balanced: return L("video_editor.smart_zoom_scale_balanced")
        case .closeup: return L("video_editor.smart_zoom_scale_closeup")
        }
    }

    private func modeTitle(_ mode: SmartZoomMode) -> String {
        switch mode {
        case .onClicks: return L("video_editor.smart_zoom_mode_clicks")
        case .continuous: return L("video_editor.smart_zoom_mode_continuous")
        }
    }

    private func blurStyleTitle(_ style: VideoBlurStyle) -> String {
        switch style {
        case .frostedGlass: return L("video_editor.blur_style_frosted")
        case .darkGlass: return L("video_editor.blur_style_dark")
        case .gaussian: return L("video_editor.blur_style_gaussian")
        case .pixelate: return L("video_editor.blur_style_pixelate")
        }
    }

    private func blurIntensityTitle(_ intensity: VideoBlurIntensity) -> String {
        switch intensity {
        case .light: return L("video_editor.blur_intensity_light")
        case .medium: return L("video_editor.blur_intensity_medium")
        case .heavy: return L("video_editor.blur_intensity_heavy")
        case .ultra: return L("video_editor.blur_intensity_ultra")
        }
    }

    private func keystrokeFilterTitle(_ filter: KeystrokeDisplayFilter) -> String {
        switch filter {
        case .all: return L("video_editor.keystrokes_filter_all")
        case .shortcutsOnly: return L("video_editor.keystrokes_filter_shortcuts")
        }
    }

    private func keystrokePositionTitle(_ position: KeystrokePosition) -> String {
        switch position {
        case .bottomCenter: return L("video_editor.keystrokes_pos_bottom_center")
        case .bottomLeft: return L("video_editor.keystrokes_pos_bottom_left")
        case .bottomRight: return L("video_editor.keystrokes_pos_bottom_right")
        case .topCenter: return L("video_editor.keystrokes_pos_top_center")
        }
    }

    private func keystrokeSizeTitle(_ size: KeystrokeSize) -> String {
        switch size {
        case .compact: return L("video_editor.keystrokes_size_compact")
        case .standard: return L("video_editor.keystrokes_size_standard")
        case .large: return L("video_editor.keystrokes_size_large")
        }
    }
}
