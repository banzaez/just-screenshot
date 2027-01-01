import AppKit
import Vision
import os.lock

/// Распознавание текста на изображении (OCR) и QR-кодов через Vision
public enum TextRecognizer {
    nonisolated private static let warmUpLock = OSAllocatedUnfairLock<Bool>(initialState: false)

    /// Однократный фоновый прогрев движка Vision (OCR + QR), чтобы первое распознавание не тормозило
    public static func warmUp() {
        let shouldRun = warmUpLock.withLock { started in
            if started { return false }
            started = true
            return true
        }
        guard shouldRun else { return }

        Task.detached(priority: .utility) {
            let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: 64,
                height: 64,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            guard let cgImage = ctx.makeImage() else { return }

            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            textRequest.automaticallyDetectsLanguage = true

            let qrRequest = VNDetectBarcodesRequest()
            qrRequest.symbologies = [.qr]

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([textRequest, qrRequest])
            } catch {
                AppLogger.capture.debug("Vision warm-up skipped: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private final class BarcodeRequestBox: @unchecked Sendable {
        let request: VNDetectBarcodesRequest
        init(_ request: VNDetectBarcodesRequest) {
            self.request = request
        }
        func cancel() {
            request.cancel()
        }
    }

    /// Распознавание QR-кодов на изображении с возвратом закодированных строк
    @MainActor
    public static func detectQRCodes(in image: NSImage) async -> [String] {
        guard let cg = ImageExporter.cgImage(from: image) else { return [] }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let box = BarcodeRequestBox(request)
        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return [] }
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                do {
                    try handler.perform([box.request])
                } catch {
                    AppLogger.capture.error("QR detection failed: \(error.localizedDescription, privacy: .public)")
                    return []
                }
                guard !Task.isCancelled else { return [] }
                let results = box.request.results ?? []
                return results.compactMap { $0.payloadStringValue }.filter { !$0.isEmpty }
            }.value
        } onCancel: {
            box.cancel()
        }
    }

    // Паттерны без учёта регистра (email, телефон)
    nonisolated private static let caseInsensitiveRegexes: [NSRegularExpression] = {
        let patterns = [
            "[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,64}",
            "(?<!\\w)(?:\\+?\\d{1,3}[-\\s]?)?(?:\\(\\d{3}\\)|\\d{3})[-\\s]\\d{3}[-\\s]?\\d{2}[-\\s]?\\d{2}\\b"
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) }
    }()

    // Паттерн номеров банковских карт (дополнительно фильтруется алгоритмом Луна)
    nonisolated private static let cardRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "\\b(?:4\\d{3}(?:[- ]?\\d{4}){3}|5[1-5]\\d{2}(?:[- ]?\\d{4}){3}|(?:222[1-9]|22[3-9]\\d|2[3-6]\\d{2}|27[01]\\d|2720)(?:[- ]?\\d{4}){3}|6(?:011|5\\d{2})(?:[- ]?\\d{4}){3}|3[47]\\d{2}[- ]?\\d{6}[- ]?\\d{5})\\b",
        options: []
    )

    /// Проверка номера банковской карты по алгоритму Луна для снижения ложных срабатываний
    nonisolated static func passesLuhnCheck(_ candidate: String) -> Bool {
        let digits = candidate.compactMap { $0.wholeNumberValue }
        guard digits.count >= 13, digits.count <= 19 else { return false }
        var sum = 0
        for (index, digit) in digits.reversed().enumerated() {
            if index % 2 == 1 {
                let doubled = digit * 2
                sum += doubled > 9 ? doubled - 9 : doubled
            } else {
                sum += digit
            }
        }
        return sum % 10 == 0
    }

    // Чувствительные к регистру префиксы API-токенов и секретов
    nonisolated private static let caseSensitiveRegexes: [NSRegularExpression] = {
        let patterns = [
            "\\b(?:ghp_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{20,}|xox[baprs]-[A-Za-z0-9-]+|sk-[A-Za-z0-9_-]{20,64}|AIza[0-9A-Za-z_-]{35})\\b"
        ]
        return patterns.compactMap { try? NSRegularExpression(pattern: $0, options: []) }
    }()

    nonisolated private static func makeTextRequest(usesLanguageCorrection: Bool) -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = usesLanguageCorrection
        request.automaticallyDetectsLanguage = true
        return request
    }

    nonisolated private static func performTextRecognition(
        on cgImage: CGImage,
        request: VNRecognizeTextRequest
    ) -> [VNRecognizedTextObservation] {
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        do {
            try handler.perform([request])
        } catch {
            AppLogger.capture.error("Text recognition failed: \(error.localizedDescription, privacy: .public)")
            return []
        }
        return request.results ?? []
    }

    nonisolated private static func performTextRecognition(on cgImage: CGImage, usesLanguageCorrection: Bool) -> [VNRecognizedTextObservation] {
        performTextRecognition(on: cgImage, request: makeTextRequest(usesLanguageCorrection: usesLanguageCorrection))
    }

    private final class TextRequestBox: @unchecked Sendable {
        let request: VNRecognizeTextRequest
        init(_ request: VNRecognizeTextRequest) {
            self.request = request
        }
        func cancel() {
            request.cancel()
        }
    }

    nonisolated public static func recognize(in cgImage: CGImage, priority: TaskPriority = .userInitiated) async -> String {
        let box = TextRequestBox(makeTextRequest(usesLanguageCorrection: true))
        return await withTaskCancellationHandler {
            await Task.detached(priority: priority) {
                guard !Task.isCancelled else { return "" }
                let observations = performTextRecognition(on: cgImage, request: box.request)
                guard !Task.isCancelled else { return "" }
                let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                return lines.joined(separator: "\n")
            }.value
        } onCancel: {
            box.cancel()
        }
    }

    @MainActor
    public static func recognize(in image: NSImage) async -> String {
        guard let cg = ImageExporter.cgImage(from: image) else { return "" }
        return await recognize(in: cg, priority: .userInitiated)
    }

    /// Поиск чувствительных данных (email, телефоны, токены, номера карт) с возвратом их рамок в координатах поинтов (NSImage.size)
    @MainActor
    public static func findSensitiveRegions(in image: NSImage) async -> [CGRect] {
        guard let cg = ImageExporter.cgImage(from: image) else { return [] }
        let pointSize = image.size.width > 0 && image.size.height > 0
            ? image.size
            : CGSize(width: cg.width, height: cg.height)
        return await findSensitiveRegions(in: cg, pointSize: pointSize)
    }

    nonisolated static func findSensitiveRegions(in cg: CGImage, pointSize: CGSize) async -> [CGRect] {
        guard pointSize.width > 0, pointSize.height > 0 else { return [] }
        let imageWidth = pointSize.width
        let imageHeight = pointSize.height
        let canvasBounds = CGRect(origin: .zero, size: pointSize)
        let box = TextRequestBox(makeTextRequest(usesLanguageCorrection: false))

        return await withTaskCancellationHandler {
            await Task.detached(priority: .userInitiated) {
                guard !Task.isCancelled else { return [] }
                let observations = performTextRecognition(on: cg, request: box.request)
                guard !Task.isCancelled, !observations.isEmpty else {
                    return []
                }

                let allRegexes = caseInsensitiveRegexes + caseSensitiveRegexes
                var matchedRects: [CGRect] = []

                for observation in observations {
                    guard let topCandidate = observation.topCandidates(1).first else { continue }
                    let string = topCandidate.string
                    let fullRange = NSRange(location: 0, length: string.utf16.count)

                    var normalizedBoxes: [CGRect] = []
                    for rx in allRegexes {
                        let matches = rx.matches(in: string, options: [], range: fullRange)
                        for match in matches {
                            if let swiftRange = Range(match.range, in: string),
                               let wordBox = try? topCandidate.boundingBox(for: swiftRange) {
                                normalizedBoxes.append(wordBox.boundingBox)
                            } else {
                                normalizedBoxes.append(observation.boundingBox)
                            }
                        }
                    }

                    if let cardRegex {
                        let cardMatches = cardRegex.matches(in: string, options: [], range: fullRange)
                        for match in cardMatches {
                            guard let swiftRange = Range(match.range, in: string),
                                  passesLuhnCheck(String(string[swiftRange])) else {
                                continue
                            }
                            if let wordBox = try? topCandidate.boundingBox(for: swiftRange) {
                                normalizedBoxes.append(wordBox.boundingBox)
                            } else {
                                normalizedBoxes.append(observation.boundingBox)
                            }
                        }
                    }

                    for box in normalizedBoxes {
                        // Vision возвращает нормализованные координаты (0..1, origin внизу слева)
                        let x = box.origin.x * imageWidth
                        let y = (1.0 - box.origin.y - box.size.height) * imageHeight
                        let width = box.size.width * imageWidth
                        let height = box.size.height * imageHeight

                        let paddedRect = CGRect(x: x - 4, y: y - 2, width: width + 8, height: height + 4)
                            .intersection(canvasBounds)
                        if !paddedRect.isNull && paddedRect.width > 1 && paddedRect.height > 1 {
                            matchedRects.append(paddedRect)
                        }
                    }
                }

                return matchedRects
            }.value
        } onCancel: {
            box.cancel()
        }
    }
}
