// Draw: on-device handwriting recognition by vote
//
// What it is: "Convert to text" for selected pen strokes, using Apple Vision on the device.
//
// Why it is interesting: Vision is tuned for photographed text, not sparse whiteboard strokes. The code renders the strokes
// in several normalised variants and lets the results vote, escalating recognizer settings only
// when nothing is found. The recognizer is injectable, so the voting logic is tested without Vision.
//
// Excerpt, trimmed for reading.

import CoreGraphics
import Vision

/// Curated excerpt: "Convert to text" reads pen strokes with Apple Vision, on device.
///
/// Vision is tuned for photographed text, not sparse whiteboard strokes. Measured on
/// synthetic block letters, it reliably read ~32 px letters with strokes ~15 % of the
/// letter height in a wide image, and sometimes swapped letters at one particular size
/// ("HI" read as "IH"). So Draw normalises the strokes into several renderings and lets
/// them vote, escalating through recognizer settings only when nothing is found.
enum HandwritingRecognizer {
    /// Line height in pixels and stroke width relative to it, per rendering.
    static let variants: [(lineHeight: CGFloat, stroke: CGFloat)] =
        [(32, 0.15), (40, 0.12), (28, 0.15), (48, 0.12), (36, 0.18)]

    enum Pass: CaseIterable, Sendable {
        case accurate        // de-DE + en-US, with language correction
        case detectLanguage  // automatic language detection, no correction
        case fast            // single letters and abbreviations
    }

    static func read(_ strokes: [Element],
                     using recognizer: @Sendable (CGImage, Pass) async throws -> [RecognizedTextLine] = recognize)
        async throws -> (lines: [RecognizedTextLine], raster: HandwritingRaster)? {
        let rasters = variants.compactMap { rasterize(strokes, lineHeight: $0.lineHeight, stroke: $0.stroke) }
        guard let first = rasters.first else { return nil }
        var attempted = false
        for pass in Pass.allCases {
            var found: [(lines: [RecognizedTextLine], raster: HandwritingRaster, text: String)] = []
            for raster in rasters {
                let lines: [RecognizedTextLine]
                do { lines = try await recognizer(raster.image, pass) } catch {
                    if !attempted { throw error }   // recognition unavailable at all
                    continue
                }
                attempted = true
                if !lines.isEmpty { found.append((lines, raster, text(of: lines))) }
            }
            // The text most renderings agree on wins; ties go to the earlier rendering.
            let votes = Dictionary(found.map { ($0.text, 1) }, uniquingKeysWith: +)
            if let best = found.max(by: { (votes[$0.text] ?? 0) < (votes[$1.text] ?? 0) }) {
                return (best.lines, best.raster)
            }
        }
        return ([], first)
    }
}
