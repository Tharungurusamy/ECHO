import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone G1 — EchoPlatform KeychainStore & Secret Masking Tests")
struct KeychainStoreTests {
    @Test("InMemoryKeychainStore saves, reads, updates, masks, and deletes secrets safely")
    func inMemoryKeychainLifecycleAndValidation() throws {
        let store = InMemoryKeychainStore()
        let account = LLMProviderKind.openai.keychainAccount

        #expect(try store.readAPIKey(for: account) == nil)
        #expect(store.hasAPIKey(for: account) == false)

        #expect(throws: KeychainStoreError.invalidSecret) {
            try store.saveAPIKey("   ", for: account)
        }
        #expect(throws: KeychainStoreError.invalidAccount) {
            try store.saveAPIKey("sk-test-secret-1234", for: "")
        }

        try store.saveAPIKey("sk-test-secret-1234", for: account)
        #expect(try store.readAPIKey(for: account) == "sk-test-secret-1234")
        #expect(store.hasAPIKey(for: account) == true)
        #expect(store.maskedSummary(for: account) == "••••••••1234")

        try store.saveAPIKey("sk-updated-secret-9876", for: account)
        #expect(try store.readAPIKey(for: account) == "sk-updated-secret-9876")
        #expect(store.maskedSummary(for: account) == "••••••••9876")

        try store.deleteAPIKey(for: account)
        #expect(try store.readAPIKey(for: account) == nil)
        #expect(store.hasAPIKey(for: account) == false)
    }

    @Test("SecurityKeychainStore writes, updates, reads, and cleans up isolated keychain items")
    func securityKeychainRoundTrip() throws {
        let isolatedService = "com.echo.desktop.tests.\(UUID().uuidString)"
        let store = SecurityKeychainStore(serviceIdentifier: isolatedService)
        let account = "test_provider_key"
        defer { try? store.deleteAPIKey(for: account) }

        #expect(try store.readAPIKey(for: account) == nil)
        try store.saveAPIKey("sk-echo-real-keychain-4321", for: account)
        #expect(try store.readAPIKey(for: account) == "sk-echo-real-keychain-4321")
        #expect(store.maskedSummary(for: account) == "••••••••4321")

        try store.saveAPIKey("sk-echo-rotated-keychain-8765", for: account)
        #expect(try store.readAPIKey(for: account) == "sk-echo-rotated-keychain-8765")

        try store.deleteAPIKey(for: account)
        #expect(try store.readAPIKey(for: account) == nil)
    }

    @Test("LLMProviderKind metadata provides non-empty fast and reasoning model defaults")
    func providerDefaults() {
        for kind in LLMProviderKind.allCases {
            #expect(!kind.displayName.isEmpty)
            #expect(!kind.defaultFastModel.isEmpty)
            #expect(!kind.defaultReasoningModel.isEmpty)
            #expect(!kind.keychainAccount.isEmpty)
        }
        #expect(LLMProviderKind.ollamaLocal.requiresAPIKey == false)
        #expect(LLMProviderKind.openai.requiresAPIKey == true)
    }
}
