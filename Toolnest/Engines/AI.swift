import Foundation
import FoundationModels

enum AIAvailability {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var reason: String {
        let availability = SystemLanguageModel.default.availability
        if case .available = availability { return "" }
        if case .unavailable(.appleIntelligenceNotEnabled) = availability {
            return "Summarize uses Apple Intelligence. Turn it on in System Settings › Apple Intelligence & Siri."
        }
        if case .unavailable(.deviceNotEligible) = availability {
            return "This Mac doesn't support Apple Intelligence, so Summarize and dictation cleanup aren't available."
        }
        if case .unavailable(.modelNotReady) = availability {
            return "Apple Intelligence is still downloading its model. Try again in a little while."
        }
        return "Apple Intelligence isn't available right now."
    }
}

enum AI {
    static func respond(instructions: String, prompt: String) async throws -> String {
        guard AIAvailability.isAvailable else { throw ToolError(AIAvailability.reason) }
        let session = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt)
        return response.content
    }

    enum SummaryStyle: String, CaseIterable, Identifiable {
        case keyPoints, paragraph, tldr, actionItems
        var id: String { rawValue }
        var title: String {
            switch self {
            case .keyPoints: "Key points"
            case .paragraph: "Short paragraph"
            case .tldr: "One sentence"
            case .actionItems: "Action items"
            }
        }
        var instruction: String {
            switch self {
            case .keyPoints: "Summarize the text as 3 to 7 concise bullet points, each starting with \"• \"."
            case .paragraph: "Summarize the text in one clear paragraph of at most 5 sentences."
            case .tldr: "Summarize the text in a single sentence."
            case .actionItems: "List the action items, decisions and deadlines in the text as bullet points starting with \"• \". If there are none, say so."
            }
        }
    }

    /// Summarizes text of any length by summarizing chunks, then the combined summaries.
    static func summarize(_ text: String, style: SummaryStyle, progress: Reporter = .none) async throws -> String {
        let chunks = chunk(text, size: 7000)
        guard !chunks.isEmpty else { throw ToolError("There's no text to summarize.") }
        let instructions = "You summarize documents faithfully. Use only facts from the text. Write in the same language as the text."
        if chunks.count == 1 {
            progress(0.3)
            return try await respond(instructions: instructions, prompt: "\(style.instruction)\n\nTEXT:\n\(chunks[0])")
        }
        var partials: [String] = []
        for (i, c) in chunks.enumerated() {
            try Task.checkCancellation()
            partials.append(try await respond(instructions: instructions, prompt: "Summarize this part of a longer document in a few bullet points.\n\nTEXT:\n\(c)"))
            progress(Double(i + 1) / Double(chunks.count + 1))
        }
        let combined = chunk(partials.joined(separator: "\n"), size: 7000).first ?? ""
        return try await respond(instructions: instructions, prompt: "These are notes from consecutive parts of one document. \(style.instruction)\n\nNOTES:\n\(combined)")
    }

    static func tidyDictation(_ text: String) async throws -> String {
        try await respond(instructions: "You clean up dictated text. Fix punctuation, capitalization and obvious recognition errors, remove filler words like um and uh. Keep the wording and meaning. Reply with only the cleaned text.",
                          prompt: text)
    }

    static func chunk(_ text: String, size: Int) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var chunks: [String] = []
        var current = ""
        for paragraph in trimmed.components(separatedBy: "\n") {
            if current.count + paragraph.count > size, !current.isEmpty {
                chunks.append(current); current = ""
            }
            if paragraph.count > size {
                var rest = Substring(paragraph)
                while !rest.isEmpty { chunks.append(String(rest.prefix(size))); rest = rest.dropFirst(size) }
            } else {
                current += (current.isEmpty ? "" : "\n") + paragraph
            }
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }
}
