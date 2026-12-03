import Foundation

/// Deterministic rule-based statement splitter that handles line breaks, quoted spans,
/// decimals, and common abbreviations without introducing fragile NLP parsing.
/// Known limitation: rare domain acronyms ending in '.' before capitalized words may split as sentences.
public struct MemoryStatementSegmenter: Sendable {
    private static let abbreviations: Set<String> = [
        "mr.", "mrs.", "ms.", "dr.", "prof.", "sr.", "jr.",
        "st.", "vs.", "etc.", "e.g.", "i.e.", "u.s.", "u.k."
    ]

    public init() {}

    /// Segments validated text into clean statement strings bounded by `configuration.maxStatementsPerInput`.
    public func segment(
        _ validatedText: String,
        configuration: MemoryIntelligenceConfiguration
    ) -> (segments: [String], wasTruncated: Bool) {
        let lineBlocks = validatedText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)

        var segments: [String] = []
        var truncated = false

        for block in lineBlocks {
            let splitSentences = splitLineIntoSentences(String(block))
            for sentence in splitSentences {
                let cleaned = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleaned.isEmpty else { continue }
                if segments.count >= configuration.maxStatementsPerInput {
                    truncated = true
                    break
                }
                segments.append(cleaned)
            }
            if truncated { break }
        }

        return (segments, truncated)
    }

    private func splitLineIntoSentences(_ line: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        var inDoubleQuotes = false

        let chars = Array(line)
        for index in chars.indices {
            let ch = chars[index]
            if ch == "\"" {
                inDoubleQuotes.toggle()
                buffer.append(ch)
                continue
            }

            buffer.append(ch)

            guard !inDoubleQuotes, ch == "." || ch == "!" || ch == "?" else {
                continue
            }

            if ch == "." {
                if isDecimalPoint(chars: chars, dotIndex: index) || endsWithAbbreviation(buffer) {
                    continue
                }
            }

            // Only split when followed by end of string or whitespace (avoids splitting URLs/versions like "v1.2").
            let nextIndex = chars.index(after: index)
            if nextIndex < chars.endIndex && !chars[nextIndex].isWhitespace {
                continue
            }

            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                result.append(trimmed)
            }
            buffer.removeAll(keepingCapacity: true)
        }

        let remainder = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty {
            result.append(remainder)
        }
        return result
    }

    private func isDecimalPoint(chars: [Character], dotIndex: Int) -> Bool {
        guard dotIndex > 0, dotIndex + 1 < chars.count else { return false }
        return chars[dotIndex - 1].isNumber && chars[dotIndex + 1].isNumber
    }

    private func endsWithAbbreviation(_ buffer: String) -> Bool {
        guard let lastToken = buffer.split(whereSeparator: { $0.isWhitespace }).last else {
            return false
        }
        return Self.abbreviations.contains(lastToken.lowercased())
    }
}
