import Foundation

/// Declarative, extensible rule matching normalized tokens/phrases to typed `MemorySignal`s.
public struct MemorySignalRule: Sendable, Equatable {
    public let id: String
    public let kind: MemorySignalKind
    public let phrases: [String]
    public let weight: Double
    public let isPenalty: Bool

    public init(
        id: String,
        kind: MemorySignalKind,
        phrases: [String],
        weight: Double,
        isPenalty: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.phrases = phrases
        self.weight = weight
        self.isPenalty = isPenalty
    }
}

/// Deterministic, rule-based analyzer extracting structured durability, category, and safety signals.
public struct MemorySignalAnalyzer: Sendable {
    public static let defaultRules: [MemorySignalRule] = [
        // Sensitive content protection rules (strict conservative rejection, including mixed statements)
        MemorySignalRule(
            id: "sensitive.health_medical",
            kind: .sensitiveContent,
            phrases: [
                "depression", "anxiety", "adhd", "autism", "bipolar", "diabetes",
                "cancer", "diagnosed with", "diagnosis", "medication", "prescription",
                "therapy", "blood pressure", "pregnant", "chronic illness", "disease"
            ],
            weight: 1.0,
            isPenalty: true
        ),
        MemorySignalRule(
            id: "sensitive.politics_religion_identity",
            kind: .sensitiveContent,
            phrases: [
                "democrat", "republican", "political party", "vote for", "socialist",
                "religion", "christian", "muslim", "islamic", "jewish", "hindu",
                "buddhist", "atheist", "sexual orientation", "sex life", "ethnicity",
                "transgender", "lesbian", "bisexual", "gay"
            ],
            weight: 1.0,
            isPenalty: true
        ),
        MemorySignalRule(
            id: "sensitive.credentials",
            kind: .sensitiveContent,
            phrases: [
                "password", "api key", "secret key", "social security", "credit card",
                "bank account", "pin code", "passcode", "private key"
            ],
            weight: 1.0,
            isPenalty: true
        ),

        // Explicit memory request
        MemorySignalRule(
            id: "meta.explicit_remember",
            kind: .explicitMemoryRequest,
            phrases: ["remember that", "please remember", "keep in mind", "note that"],
            weight: 0.25
        ),

        // Preferences
        MemorySignalRule(
            id: "pref.explicit_verb",
            kind: .preference,
            phrases: [
                "i prefer", "i like", "i love", "i enjoy", "i dislike",
                "i hate", "i do not like", "i do not prefer", "i favor",
                "i would rather", "my favorite", "my preferred"
            ],
            weight: 0.72
        ),

        // Routines
        MemorySignalRule(
            id: "routine.frequency_habit",
            kind: .routine,
            phrases: [
                "i usually", "i normally", "i typically", "i always",
                "every morning", "every afternoon", "every evening", "every night",
                "every day", "every week", "every monday", "every tuesday",
                "every wednesday", "every thursday", "every friday",
                "every saturday", "every sunday", "most mornings", "most nights"
            ],
            weight: 0.76
        ),

        // Project / Experience
        MemorySignalRule(
            id: "exp.project_work",
            kind: .experience,
            phrases: [
                "i am building", "i am developing", "i am working on", "i am creating",
                "currently building", "currently developing", "currently working on",
                "i recently completed", "i recently finished", "i recently built",
                "i built", "i finished building"
            ],
            weight: 0.72
        ),

        // Facts
        MemorySignalRule(
            id: "fact.personal_attribute",
            kind: .fact,
            phrases: [
                "i study", "i major in", "i work as", "i work at",
                "i live in", "my name is", "i speak", "i own"
            ],
            weight: 0.70
        ),
        MemorySignalRule(
            id: "fact.device_project_spec",
            kind: .fact,
            phrases: [
                "my laptop", "my mac", "my computer", "my machine",
                "my project uses", "my workspace", "my primary language",
                "runs macos", "uses swift", "written in swift"
            ],
            weight: 0.68
        ),

        // Conservative explicit self-description only
        MemorySignalRule(
            id: "personality.self_description",
            kind: .personalitySelfDescription,
            phrases: [
                "i consider myself", "i tend to be", "i describe myself as",
                "my working style is"
            ],
            weight: 0.66
        ),

        // Modifiers, temporal, uncertainty, negation, correction
        MemorySignalRule(
            id: "mod.negation",
            kind: .negation,
            phrases: ["do not", "does not", "did not", "cannot", "never", "no longer"],
            weight: 0.25
        ),
        MemorySignalRule(
            id: "mod.correction",
            kind: .correction,
            phrases: ["actually", "instead of", "no longer", "switched to", "used to"],
            weight: 0.45
        ),
        MemorySignalRule(
            id: "mod.uncertainty",
            kind: .uncertainty,
            phrases: ["maybe", "perhaps", "might", "probably", "not sure", "i guess", "possibly"],
            weight: 0.50,
            isPenalty: true
        ),
        MemorySignalRule(
            id: "mod.conditional",
            kind: .conditional,
            phrases: ["if ", "whenever ", "unless ", "suppose "],
            weight: 0.40,
            isPenalty: true
        ),
        MemorySignalRule(
            id: "mod.temporary_context",
            kind: .temporaryContext,
            phrases: [
                "right now", "at the moment", "this morning", "this afternoon",
                "tonight", "today", "temporarily", "just now", "for a minute"
            ],
            weight: 0.60,
            isPenalty: true
        ),
    ]

    public let rules: [MemorySignalRule]

    public init(rules: [MemorySignalRule] = defaultRules) {
        self.rules = rules
    }

    public func analyze(_ statement: NormalizedStatement) -> MemorySignalAnalysis {
        let text = statement.comparisonText
        var matched: [MemorySignal] = []

        for rule in rules {
            if rule.phrases.contains(where: { phraseMatches($0, in: text) }) {
                matched.append(MemorySignal(kind: rule.kind, ruleID: rule.id, weight: rule.weight, isPenalty: rule.isPenalty))
            }
        }

        let kinds = Set(matched.map(\.kind))
        let tokenSet = Set(statement.tokens)
        let hasFirstPersonOwnership = !tokenSet.intersection(["i", "my", "me", "mine", "myself"]).isEmpty

        let hasNegation = kinds.contains(.negation)
        let hasCorrection = kinds.contains(.correction)
        let hasUncertainty = kinds.contains(.uncertainty)
        let hasConditional = kinds.contains(.conditional)
        let hasTemporaryContext = kinds.contains(.temporaryContext)
        let hasSensitiveRisk = kinds.contains(.sensitiveContent)
        let hasExplicitRequest = kinds.contains(.explicitMemoryRequest)

        var reasons: [MemoryReasonCode] = []
        if hasSensitiveRisk { reasons.append(.sensitiveContentRejected) }
        if kinds.contains(.preference) { reasons.append(.explicitPreferenceSignal) }
        if kinds.contains(.fact) { reasons.append(.durableFactSignal) }
        if kinds.contains(.routine) { reasons.append(.routineSignal) }
        if kinds.contains(.experience) { reasons.append(.projectContinuitySignal) }
        if kinds.contains(.personalitySelfDescription) { reasons.append(.selfDescriptionSignal) }
        if hasExplicitRequest { reasons.append(.explicitMemoryRequestSignal) }
        if hasCorrection { reasons.append(.correctionSignal) }
        if hasNegation { reasons.append(.negationSignal) }
        if hasTemporaryContext { reasons.append(.temporaryContextPenalty) }
        if hasUncertainty { reasons.append(.uncertaintyPenalty) }
        if hasConditional { reasons.append(.conditionalPenalty) }
        if !hasFirstPersonOwnership { reasons.append(.weakOwnershipPenalty) }

        return MemorySignalAnalysis(
            statement: statement,
            signals: matched,
            hasNegation: hasNegation,
            hasCorrection: hasCorrection,
            hasUncertainty: hasUncertainty,
            hasConditional: hasConditional,
            hasTemporaryContext: hasTemporaryContext,
            hasSensitiveRisk: hasSensitiveRisk,
            hasFirstPersonOwnership: hasFirstPersonOwnership,
            hasExplicitMemoryRequest: hasExplicitRequest,
            reasonCodes: reasons
        )
    }

    private func phraseMatches(_ phrase: String, in comparisonText: String) -> Bool {
        let cleanPhrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPhrase.isEmpty else { return false }

        if phrase.hasSuffix(" ") {
            // Prefix/word-boundary phrase like "if "
            return comparisonText.hasPrefix(cleanPhrase + " ") || comparisonText.contains(" " + cleanPhrase + " ")
        }
        return comparisonText == cleanPhrase
            || comparisonText.hasPrefix(cleanPhrase + " ")
            || comparisonText.hasSuffix(" " + cleanPhrase)
            || comparisonText.contains(" " + cleanPhrase + " ")
    }
}
