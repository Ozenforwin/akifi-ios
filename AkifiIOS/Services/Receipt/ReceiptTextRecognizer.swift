import CoreGraphics
import Foundation
import Vision

/// Reads the text of a receipt photo on the phone (Apple Vision).
protocol ReceiptTextRecognizing: Sendable {
    /// The lines of `image` (upright), top to bottom; empty when nothing
    /// is readable.
    func recognize(_ image: CGImage) async -> [ReceiptTextLine]
}

/// `VNRecognizeTextRequest`, accurate, with the languages receipts come in
/// (Russian, English, Vietnamese and whatever else the device supports).
struct ReceiptTextRecognizer: ReceiptTextRecognizing {
    static let preferredLanguages = ["ru-RU", "en-US", "vi-VT", "uk-UA", "de-DE", "fr-FR", "es-ES", "id-ID", "th-TH"]

    func recognize(_ image: CGImage) async -> [ReceiptTextLine] {
        await Task.detached(priority: .userInitiated) {
            Self.recognizeSync(image)
        }.value
    }

    private static func recognizeSync(_ image: CGImage) -> [ReceiptTextLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let languages = preferredLanguages.filter { supported.contains($0) }
            if !languages.isEmpty { request.recognitionLanguages = languages }
        }
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = request.results ?? []
        return observations.compactMap { observation -> ReceiptTextLine? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let b = observation.boundingBox
            // Vision: origin bottom-left → top-left, like the view.
            let box = CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
            return ReceiptTextLine(text: text, box: box, confidence: candidate.confidence)
        }
        .sorted { $0.box.minY != $1.box.minY ? $0.box.minY < $1.box.minY : $0.box.minX < $1.box.minX }
    }
}
