// Draw: "Diagram from Text" with Apple's on-device language model
//
// What it is: the pipeline behind Diagram from Text. A description goes to the system language
// model (FoundationModels, Apple Intelligence) with guided generation, so the model can only
// answer with nodes and arrows. The draft is checked, repaired where safe, and turned into
// Mermaid flowchart text. The person sees a live preview and the Mermaid text, can edit it,
// and only then inserts it. The insert is one Undo step, like a Mermaid import.
//
// Why it is interesting: small on-device models make predictable mistakes. This code expects
// them instead of hoping for the best: a schema the model must fill, greedy sampling, a strict
// validator that explains problems in words the model understands, exactly one corrective
// retry, and a lenient last pass. The model sits behind a protocol, so the whole pipeline is
// unit-tested with a stand-in, including the retry path and every error mapping.
// Nothing leaves the device.
//
// Excerpt, trimmed for reading.

import Foundation
import FoundationModels

/// The language model behind "Diagram from Text". A protocol so the pipeline runs in tests, and
/// on devices without the model, with a stand-in.
protocol DiagramGenerating: Sendable {
    var availability: DiagramModelAvailability { get }
    func draft(instructions: String, prompt: String) async throws -> DiagramDraft
}
/// Description → model draft → checked Mermaid flowchart text, which the Mermaid import turns into
/// shapes and bound arrows. Mermaid is the hand-over on purpose: the person can read and correct it
/// before inserting.
enum DiagramFromText {
    /// Longest description passed on; the on-device model's context is small.
    static let maxDescriptionLength = 4_000
    static let maxNodes = 24
    static func prompt(for description: String, correcting problem: String? = nil) -> String {
        var text = "Description:\n" + description.trimmingCharacters(in: .whitespacesAndNewlines)
        if let problem {
            text += "\n\nYour previous diagram could not be used: \(problem) Answer with a corrected diagram."
        }
        return text
    }
    /// A draft that is no usable diagram gets one corrective second attempt; that one is taken
    /// as far as it goes (broken arrows dropped).
    static func mermaid(for description: String, direction: MermaidDirection = .leftRight,
                        using generator: any DiagramGenerating) async throws -> String {
        let description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !description.isEmpty else { throw DiagramTextError.emptyDescription }
        guard description.count <= maxDescriptionLength else { throw DiagramTextError.descriptionTooLong }
        guard generator.availability == .available else { throw DiagramTextError.unavailable(generator.availability) }
        let first = try await generator.draft(instructions: instructions, prompt: prompt(for: description))
        try Task.checkCancellation()
        switch mermaid(first, direction: direction, lenient: false) {
        case .success(let text): return text
        case .failure(let problem):
            let second = try await generator.draft(instructions: instructions,
                                                   prompt: prompt(for: description, correcting: problem.reason))
            try Task.checkCancellation()
            guard case .success(let text) = mermaid(second, direction: direction, lenient: true) else {
                throw DiagramTextError.unusable
            }
            return text
        }
    }

    /// The draft as Mermaid text that `MermaidParser` accepts. Strict by default: arrows that point
    /// nowhere, or nodes without any arrows, are a problem. `lenient` drops what is broken.
    static func mermaid(_ draft: DiagramDraft, direction: MermaidDirection = .leftRight,
                        lenient: Bool = false) -> Result<String, Problem> {
        // … clean labels, drop duplicate ids, keep one topic per mind map
        // Arrows by node index; a model sometimes writes the label where the id belongs.
        func resolve(_ reference: String) -> Int? {
            let key = reference.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return known[key] ?? byLabel[key]
        }
        for edge in draft.edges {
            guard let from = resolve(edge.from), let to = resolve(edge.to) else {
                if lenient { continue }
                let missing = resolve(edge.from) == nil ? edge.from : edge.to
                return .failure(Problem(reason: "An arrow uses the id \"\(missing)\", which is not the id of a node."))
            }
            // … dedupe, drop self-loops
        }
        if !lenient, nodes.count > 1, edges.isEmpty { return .failure(Problem(reason: "It has no arrows between its nodes.")) }
        // A small model tends to string the aspects of a mind map together one after another.
        // A mind map that is a single chain is meant as a star around its subject.
        // … (rewires a pure chain into root → every aspect)
        // A node whose arrows carry answers is a decision, whatever the model called it.
        for i in nodes.indices where nodes[i].kind == .step && edges.filter({ $0.from == i && !$0.label.isEmpty }).count > 1 {
            nodes[i].kind = .decision
        }
        // … emit "flowchart LR", one line per node and arrow, labels escaped
        let text = lines.joined(separator: "\n")
        guard (try? MermaidParser.parse(text)) != nil else {
            return .failure(Problem(reason: "Its labels contain characters that cannot be drawn."))
        }
        return .success(text)
    }
}

/// The system's on-device language model: no network, no account, the description stays on the device.
struct SystemDiagramGenerator: DiagramGenerating {
    func draft(instructions: String, prompt: String) async throws -> DiagramDraft {
        // A session per answer: the corrective attempt restates everything it needs.
        let session = LanguageModelSession(model: .default, instructions: instructions)
        do {
            let response = try await session.respond(to: prompt, generating: GeneratedDiagram.self,
                                                     options: GenerationOptions(samplingMode: .greedy))
            return response.content.draft
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: throw DiagramTextError.declined
            case .unsupportedLanguageOrLocale: throw DiagramTextError.unsupportedLanguage
            case .exceededContextWindowSize: throw DiagramTextError.descriptionTooLong
            case .assetsUnavailable: throw DiagramTextError.unavailable(.preparing)
            // The answer did not fit the schema: the pipeline asks once more.
            case .decodingFailure: return DiagramDraft(nodes: [])
            default: throw error
            }
        }
    }
}
/// Guided generation: the model can only answer in this shape.
@Generable(description: "A diagram made of nodes and arrows")
struct GeneratedDiagram {
    // Asked first so the model settles on one kind of diagram before it writes nodes.
    @Guide(description: "flowchart for a process whose steps happen one after another; mindmap for a subject with aspects, such as a topic, a strategy, a structure or a list of ideas", .anyOf(["flowchart", "mindmap"]))
    var type: String
    @Guide(description: "The nodes of the diagram, at most 24", .maximumCount(24))
    var nodes: [GeneratedNode]
    @Guide(description: "The arrows between the nodes")
    var edges: [GeneratedEdge]
}
@Generable
struct GeneratedNode {
    @Guide(description: "Unique id: n1, n2, n3 and so on")
    var id: String
    @Guide(description: "Label of at most five words, in the language of the description")
    var label: String
    @Guide(description: "start for the first step and end for a final step of a flowchart, decision for a yes/no question, topic for the subject of a mindmap, step for everything else", .anyOf(["start", "step", "decision", "end", "topic"]))
    var kind: String
}
