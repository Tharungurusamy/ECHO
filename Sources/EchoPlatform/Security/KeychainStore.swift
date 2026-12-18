import Foundation
import Security

/// Supported LLM provider backends configured in ECHO (`PHASE-G G1`).
public enum LLMProviderKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case openai = "openai"
    case anthropic = "anthropic"
    case gemini = "gemini"
    case ollamaLocal = "ollama_local"
    case custom = "custom"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openai: "OpenAI"
        case .anthropic: "Anthropic"
        case .gemini: "Google Gemini"
        case .ollamaLocal: "Local (Ollama)"
        case .custom: "Custom (MLX / LM Studio / Groq / OpenRouter)"
        }
    }

    public var requiresAPIKey: Bool {
        self != .ollamaLocal && self != .custom
    }

    public var supportsOptionalAPIKey: Bool {
        self != .ollamaLocal
    }

    public var keychainAccount: String {
        "llm_api_key_\(rawValue)"
    }

    public var defaultFastModel: String {
        switch self {
        case .openai: "gpt-4o-mini"
        case .anthropic: "claude-3-5-haiku-latest"
        case .gemini: "gemini-2.5-flash"
        case .ollamaLocal: "qwen2.5:7b"
        case .custom: "mlx-community/Qwen2.5-7B-Instruct-4bit"
        }
    }

    public var defaultReasoningModel: String {
        switch self {
        case .openai: "gpt-4o"
        case .anthropic: "claude-3-7-sonnet-latest"
        case .gemini: "gemini-2.5-pro"
        case .ollamaLocal: "qwen2.5:14b"
        case .custom: "mlx-community/Qwen2.5-14B-Instruct-4bit"
        }
    }

    public var defaultBaseURL: String? {
        switch self {
        case .openai: "https://api.openai.com/v1"
        case .anthropic: "https://api.anthropic.com/v1"
        case .gemini: "https://generativelanguage.googleapis.com/v1beta/openai"
        case .ollamaLocal: "http://127.0.0.1:11434/v1"
        case .custom: "http://127.0.0.1:8080/v1"
        }
    }
}

/// Model execution tier routed per task complexity (`fast` vs `reasoning`).
public enum LLMModelTier: String, CaseIterable, Codable, Identifiable, Sendable {
    case fast
    case reasoning

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .fast: "Fast (Low Latency)"
        case .reasoning: "Reasoning (Deep Synthesis)"
        }
    }
}

/// Errors emitted when storing, loading, or deleting credentials in macOS Keychain.
public enum KeychainStoreError: Error, Equatable, LocalizedError, Sendable {
    case invalidAccount
    case invalidSecret
    case encodingFailed
    case unexpectedData
    case osStatus(Int32)

    public var errorDescription: String? {
        switch self {
        case .invalidAccount:
            return "Keychain account identifier must not be empty."
        case .invalidSecret:
            return "API key must not be empty or whitespace."
        case .encodingFailed:
            return "Failed to UTF-8 encode Keychain secret."
        case .unexpectedData:
            return "Keychain item contained malformed secret data."
        case .osStatus(let status):
            return SecCopyErrorMessageString(status, nil) as String?
                ?? "Keychain operation failed (OSStatus \(status))."
        }
    }
}

/// Abstraction over macOS Keychain secret storage enabling deterministic headless tests (`G1`).
public protocol KeychainStoring: Sendable {
    func saveAPIKey(_ apiKey: String, for account: String) throws
    func readAPIKey(for account: String) throws -> String?
    func deleteAPIKey(for account: String) throws
    func hasAPIKey(for account: String) -> Bool
}

public extension KeychainStoring {
    func hasAPIKey(for account: String) -> Bool {
        (try? readAPIKey(for: account)) != nil
    }

    func maskedSummary(for account: String) -> String? {
        guard let secret = try? readAPIKey(for: account) else { return nil }
        return SecretMasker.maskedSummary(for: secret)
    }

    func saveAPIKey(_ apiKey: String, for provider: LLMProviderKind) throws {
        try saveAPIKey(apiKey, for: provider.keychainAccount)
    }

    func readAPIKey(for provider: LLMProviderKind) throws -> String? {
        try readAPIKey(for: provider.keychainAccount)
    }

    func deleteAPIKey(for provider: LLMProviderKind) throws {
        try deleteAPIKey(for: provider.keychainAccount)
    }

    func hasAPIKey(for provider: LLMProviderKind) -> Bool {
        hasAPIKey(for: provider.keychainAccount)
    }

    func maskedSummary(for provider: LLMProviderKind) -> String? {
        maskedSummary(for: provider.keychainAccount)
    }
}

/// Formatting helper guaranteeing raw API keys never surface in UI labels or logs.
public enum SecretMasker {
    public static func maskedSummary(for secret: String) -> String? {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let suffix = trimmed.count >= 4 ? String(trimmed.suffix(4)) : String(repeating: "•", count: trimmed.count)
        return "••••••••\(suffix)"
    }
}

/// Production macOS Keychain adapter (`Security.framework`, `kSecClassGenericPassword`).
/// Secrets are never written to `UserDefaults`, SQLite, files on disk, or logs.
public final class SecurityKeychainStore: KeychainStoring, @unchecked Sendable {
    public let serviceIdentifier: String

    public init(serviceIdentifier: String = "com.echo.desktop.llm") {
        self.serviceIdentifier = serviceIdentifier
    }

    public func saveAPIKey(_ apiKey: String, for account: String) throws {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAccount.isEmpty else { throw KeychainStoreError.invalidAccount }
        let cleanSecret = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSecret.isEmpty else { throw KeychainStoreError.invalidSecret }
        guard let secretData = cleanSecret.data(using: .utf8) else {
            throw KeychainStoreError.encodingFailed
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: cleanAccount,
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: secretData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = secretData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainStoreError.osStatus(addStatus)
            }
            return
        }
        throw KeychainStoreError.osStatus(updateStatus)
    }

    public func readAPIKey(for account: String) throws -> String? {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAccount.isEmpty else { throw KeychainStoreError.invalidAccount }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: cleanAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainStoreError.osStatus(status)
        }
        guard let data = item as? Data,
              let decoded = String(data: data, encoding: .utf8) else {
            throw KeychainStoreError.unexpectedData
        }
        return decoded
    }

    public func deleteAPIKey(for account: String) throws {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAccount.isEmpty else { throw KeychainStoreError.invalidAccount }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceIdentifier,
            kSecAttrAccount as String: cleanAccount,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound {
            return
        }
        throw KeychainStoreError.osStatus(status)
    }
}

/// Thread-safe in-memory Keychain double for isolated unit and AppDelegate tests.
public final class InMemoryKeychainStore: KeychainStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: String] = [:]

    public init(initialSecrets: [String: String] = [:]) {
        self.storage = initialSecrets
    }

    public func saveAPIKey(_ apiKey: String, for account: String) throws {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAccount.isEmpty else { throw KeychainStoreError.invalidAccount }
        let cleanSecret = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSecret.isEmpty else { throw KeychainStoreError.invalidSecret }
        lock.withLock {
            storage[cleanAccount] = cleanSecret
        }
    }

    public func readAPIKey(for account: String) throws -> String? {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAccount.isEmpty else { throw KeychainStoreError.invalidAccount }
        return lock.withLock {
            storage[cleanAccount]
        }
    }

    public func deleteAPIKey(for account: String) throws {
        let cleanAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanAccount.isEmpty else { throw KeychainStoreError.invalidAccount }
        lock.withLock {
            _ = storage.removeValue(forKey: cleanAccount)
        }
    }
}
