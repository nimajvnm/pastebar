import Foundation
import Vision

/// Pulls text out of copied images.
///
/// The result is written to the item's `fullText`, which is already wired into
/// the FTS5 index — so a screenshot becomes findable by what it says without
/// any new search machinery. Nothing else writes `fullText` for images, so the
/// column was sitting empty for exactly this.
enum TextRecognizer {
    /// Screenshots of dense UI are the common case, so accuracy beats latency:
    /// this runs off the main actor after the entry is already saved, and a
    /// slower, better pass costs the user nothing.
    static func text(in imageData: Data) async -> String {
        await withCheckedContinuation { continuation in
            let request = VNRecognizeTextRequest { request, _ in
                let observations = request.results as? [VNRecognizedTextObservation] ?? []
                let lines = observations.compactMap {
                    $0.topCandidates(1).first?.string
                }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(data: imageData, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(returning: "")
            }
        }
    }
}
