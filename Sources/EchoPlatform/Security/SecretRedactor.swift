import Foundation

/// Output of `SecretRedactor.redact(_:)` tracking sanitized text and match categories (`PHASE-M M2`).
public struct SecretRedactionResult: Equatable, Sendable {
    public let sanitizedText: String
    public let redactionCount: Int
    public let matchedCategories: [String]

    public var didRedactSecrets: Bool { redactionCount > 0 }

    public init(sanitizedText: String, redactionCount: Int, matchedCategories: [String]) {
        self.sanitizedText = sanitizedText
        self.redactionCount = redactionCount
        self.matchedCategories = matchedCategories
    }
}

/// Strips API keys, bearer/basic auth headers, private keys, password assignments, and high-entropy secret tokens
/// before any Tier 1/2 Perception payload can leave `EchoPlatform` (`PHASE-M M2`).
public enum SecretRedactor {
    private static let replacement = "[REDACTED_SECRET]"

    private struct PatternRule: Sendable {
        let category: String
        let regex: NSRegularExpression
        let keepsPrefixGroupOne: Bool
    }

    private static let compiledRules: [PatternRule] = {
        let specs: [(String, String, NSRegularExpression.Options, Bool)] = [
            // Private key PEM blocks
            ("pem_private_key", #"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"#, [], false),
            // Authorization Bearer / Basic headers or standalone tokens
            ("bearer_token", #"\b(Bearer\s+)[A-Za-z0-9\-._~+/]+=*"#, [.caseInsensitive], true),
            ("basic_auth", #"\b(Basic\s+)[A-Za-z0-9+/=]{12,}"#, [.caseInsensitive], true),
            // Provider-prefixed API keys & tokens
            ("openai_or_anthropic_key", #"\bsk-(?:proj-|ant-[a-z0-9]+-|live-|test-)?[A-Za-z0-9_-]{16,}\b"#, [], false),
            ("google_api_key", #"\bAIza[0-9A-Za-z_-]{20,}\b"#, [], false),
            ("github_token", #"\b(?:gh[pousr]_[A-Za-z0-9_]{16,}|github_pat_[A-Za-z0-9_]{20,})\b"#, [], false),
            ("gitlab_token", #"\bglpat-[A-Za-z0-9_-]{16,}\b"#, [], false),
            ("slack_token", #"\bxox[abps]-[0-9A-Za-z-]{16,}\b"#, [], false),
            ("aws_access_key", #"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, [], false),
            ("huggingface_token", #"\bhf_[A-Za-z0-9]{16,}\b"#, [], false),
            ("jwt_token", #"\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]{6,})?\b"#, [], false),
            // Key/password assignment syntax (preserves key prefix, replaces secret value)
            ("secret_assignment", #"((?:api[_-]?key|access[_-]?token|refresh[_-]?token|client[_-]?secret|secret[_-]?key|private[_-]?key|password|passwd|pwd|auth[_-]?token)\s*[:=]\s*["']?)[^\s"';,]{4,}(["']?)"#, [.caseInsensitive], true),
            // URL embedded credentials user:pass@host
            ("url_credentials", #"(https?://[^/\s:@]+:)[^/\s@]+@"#, [.caseInsensitive], true),
        ]

        return specs.compactMap { category, pattern, options, keepsPrefix in
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else {
                return nil
            }
            return PatternRule(category: category, regex: regex, keepsPrefixGroupOne: keepsPrefix)
        }
    }()

    /// Redacts known secret patterns and high-entropy credentials cleanly from text.
    public static func redact(_ text: String) -> SecretRedactionResult {
        guard !text.isEmpty else {
            return SecretRedactionResult(sanitizedText: "", redactionCount: 0, matchedCategories: [])
        }

        var working = text
        var totalRedactions = 0
        var categories: Set<String> = []

        for rule in compiledRules {
            let nsRange = NSRange(working.startIndex..<working.endIndex, in: working)
            let matches = rule.regex.matches(in: working, options: [], range: nsRange)
            guard !matches.isEmpty else { continue }

            let mutable = NSMutableString(string: working)
            for match in matches.reversed() {
                if rule.keepsPrefixGroupOne && match.numberOfRanges > 1 {
                    let prefixRange = match.range(at: 1)
                    let prefix = prefixRange.location != NSNotFound
                        ? (working as NSString).substring(with: prefixRange)
                        : ""
                    let suffix: String
                    if match.numberOfRanges > 2 {
                        let suffixRange = match.range(at: 2)
                        suffix = suffixRange.location != NSNotFound
                            ? (working as NSString).substring(with: suffixRange)
                            : (rule.category == "url_credentials" ? "@" : "")
                    } else {
                        suffix = (rule.category == "url_credentials") ? "@" : ""
                    }
                    mutable.replaceCharacters(in: match.range, with: "\(prefix)\(replacement)\(suffix)")
                } else {
                    mutable.replaceCharacters(in: match.range, with: replacement)
                }
                totalRedactions += 1
                categories.insert(rule.category)
            }
            working = mutable as String
        }

        // Second pass: scrub unprefixed high-entropy standalone tokens (length >= 24 with mixed char classes).
        if let tokenRegex = try? NSRegularExpression(pattern: #"\b[A-Za-z0-9+/=_-]{24,}\b"#, options: []) {
            let nsRange = NSRange(working.startIndex..<working.endIndex, in: working)
            let matches = tokenRegex.matches(in: working, options: [], range: nsRange)
            if !matches.isEmpty {
                let mutable = NSMutableString(string: working)
                for match in matches.reversed() {
                    let token = (working as NSString).substring(with: match.range)
                    guard token != replacement, isLikelyHighEntropySecret(token) else { continue }
                    mutable.replaceCharacters(in: match.range, with: replacement)
                    totalRedactions += 1
                    categories.insert("high_entropy_token")
                }
                working = mutable as String
            }
        }

        return SecretRedactionResult(
            sanitizedText: working,
            redactionCount: totalRedactions,
            matchedCategories: categories.sorted()
        )
    }

    /// Computes Shannon entropy (bits/char) to detect random credentials without false-positiving prose or file names.
    public static func shannonEntropy(_ text: String) -> Double {
        guard !text.isEmpty else { return 0.0 }
        var counts: [Character: Int] = [:]
        for ch in text {
            counts[ch, default: 0] += 1
        }
        let len = Double(text.count)
        var entropy = 0.0
        for count in counts.values {
            let p = Double(count) / len
            entropy -= p * log2(p)
        }
        return entropy
    }

    private static func isLikelyHighEntropySecret(_ token: String) -> Bool {
        guard token.count >= 24 else { return false }
        // Skip common snake/camel identifier patterns lacking digits.
        let hasDigit = token.contains(where: { $0.isNumber })
        let hasUpper = token.contains(where: { $0.isUppercase })
        let hasLower = token.contains(where: { $0.isLowercase })
        let classCount = (hasDigit ? 1 : 0) + (hasUpper ? 1 : 0) + (hasLower ? 1 : 0)
        guard classCount >= 3 || (hasDigit && (hasUpper || hasLower) && token.count >= 32) else {
            return false
        }
        return shannonEntropy(token) >= 3.6
    }
}
