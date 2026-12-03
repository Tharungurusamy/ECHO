import Foundation

/// Validation result before statement segmentation.
public enum InputValidationOutcome: Sendable, Equatable {
    case valid(String)
    case invalid(MemoryReasonCode)
}

/// Deterministic, meaning-preserving Unicode and whitespace normalizer.
public struct MemoryTextNormalizer: Sendable {
    private static let contractionMap: [(contraction: String, expansion: String)] = [
        ("don't", "do not"),
        ("doesn't", "does not"),
        ("didn't", "did not"),
        ("can't", "cannot"),
        ("won't", "will not"),
        ("isn't", "is not"),
        ("aren't", "are not"),
        ("wasn't", "was not"),
        ("weren't", "were not"),
        ("haven't", "have not"),
        ("hasn't", "has not"),
        ("shouldn't", "should not"),
        ("wouldn't", "would not"),
        ("couldn't", "could not"),
        ("i'm", "i am"),
        ("i've", "i have"),
        ("i'll", "i will"),
        ("i'd", "i would"),
        ("it's", "it is"),
        ("that's", "that is"),
        ("there's", "there is"),
    ]

    public init() {}

    /// Validates raw user-supplied input strictly against size, emptiness, and control-character safety.
    public func validateRawInput(
        _ rawText: String,
        configuration: MemoryIntelligenceConfiguration
    ) -> InputValidationOutcome {
        let nfc = rawText.precomposedStringWithCanonicalMapping
        if nfc.count > configuration.maxInputLength {
            return .invalid(.oversizedInputRejected)
        }

        // Reject malformed inputs containing null bytes or disallowed ASCII control characters.
        for scalar in nfc.unicodeScalars {
            let v = scalar.value
            if v == 0 || ((v < 0x20 || v == 0x7F) && v != 0x09 && v != 0x0A && v != 0x0D) {
                return .invalid(.malformedInputRejected)
            }
        }

        let trimmed = nfc.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .invalid(.emptyInputRejected)
        }
        return .valid(nfc)
    }

    /// Normalizes one statement conservatively for storage (`normalizedText`) and lexical comparison (`comparisonText`).
    public func normalizeStatement(_ rawSegment: String) -> NormalizedStatement {
        let nfc = rawSegment.precomposedStringWithCanonicalMapping
        let unifiedQuotes = nfc
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")

        let collapsedWhitespace = collapseWhitespace(unifiedQuotes)
        let conservativeSurface = normalizeTrailingPunctuation(collapsedWhitespace)
        let lowercased = conservativeSurface.lowercased()
        let expanded = expandContractions(in: lowercased)

        let strippedPunctuation = expanded
            .unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) || $0 == " " ? Character($0) : " " }
        let comparisonText = String(strippedPunctuation)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")

        let tokens = comparisonText.split(separator: " ").map(String.init)

        return NormalizedStatement(
            originalSegment: collapsedWhitespace,
            normalizedText: conservativeSurface,
            comparisonText: comparisonText,
            tokens: tokens
        )
    }

    private func collapseWhitespace(_ input: String) -> String {
        input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func normalizeTrailingPunctuation(_ input: String) -> String {
        guard !input.isEmpty else { return input }
        var result = input
        // Collapse repeated sentence-ending marks such as "!!!" or "..." cautiously.
        while result.hasSuffix("!!") || result.hasSuffix("??") {
            result.removeLast()
        }
        return result
    }

    private func expandContractions(in text: String) -> String {
        let words = text.split(separator: " ", omittingEmptySubsequences: true)
        var out: [String] = []
        out.reserveCapacity(words.count)

        for rawWord in words {
            let word = String(rawWord)
            let trailingPunct = word.last.flatMap { ".!?,;:".contains($0) ? $0 : nil }
            let core = trailingPunct != nil ? String(word.dropLast()) : word
            if let match = Self.contractionMap.first(where: { $0.contraction == core }) {
                out.append(trailingPunct.map { "\(match.expansion)\($0)" } ?? match.expansion)
            } else {
                out.append(word)
            }
        }
        return out.joined(separator: " ")
    }
}
