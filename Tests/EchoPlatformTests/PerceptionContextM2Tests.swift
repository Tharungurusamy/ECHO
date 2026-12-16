import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone M2 — SecretRedactor Corpus, Tier 0 AppContextProvider & On-Trigger AXContextReader Tests")
struct PerceptionContextM2Tests {
    @Test("SecretRedactor strips API keys, bearer/basic auth, URL credentials, password assignments, PEM keys, and high-entropy tokens while preserving normal prose")
    func secretRedactorCorpus() {
        let openAI = "sk-" + "proj-abcDEF1234567890xyzUVW"
        let anthropic = "sk-ant-" + "api03-1234567890abcdefghijKLMN"
        let google = "AIza" + "SyDummyKey1234567890abcdef"
        let github = "ghp_" + "AbCdEf1234567890GhIjKlMnOpQr"
        let aws = "AKIA" + "IOSFODNN7EXAMPLE"
        let jwt = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3OCJ9.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV"
        let pem = "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEAtest\n-----END RSA PRIVATE KEY-----"
        let highEntropy = "x9K2mP7qR4tV8wZ1bN5cF3gH6jL0yA"

        let rawCorpus = """
        OpenAI=\(openAI)
        Anthropic: \(anthropic)
        Google \(google)
        GitHub \(github)
        AWS \(aws)
        Authorization: Bearer myTopSecretTokenValue_998877
        Header Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==
        DB https://admin:s3cr3tPass@db.internal.local:5432/prod
        api_key="super_secret_value_123"
        password: myPassword99
        JWT \(jwt)
        \(pem)
        RawEntropy \(highEntropy)
        Safe note: swift build --target EchoPlatform passes cleanly on line 42.
        """

        let result = SecretRedactor.redact(rawCorpus)
        #expect(result.didRedactSecrets == true)
        #expect(result.redactionCount >= 12)
        #expect(!result.sanitizedText.contains(openAI))
        #expect(!result.sanitizedText.contains(anthropic))
        #expect(!result.sanitizedText.contains(google))
        #expect(!result.sanitizedText.contains(github))
        #expect(!result.sanitizedText.contains(aws))
        #expect(!result.sanitizedText.contains("myTopSecretTokenValue_998877"))
        #expect(!result.sanitizedText.contains("QWxhZGRpbjpvcGVuIHNlc2FtZQ=="))
        #expect(!result.sanitizedText.contains("s3cr3tPass"))
        #expect(!result.sanitizedText.contains("super_secret_value_123"))
        #expect(!result.sanitizedText.contains("myPassword99"))
        #expect(!result.sanitizedText.contains(jwt))
        #expect(!result.sanitizedText.contains("MIIEowIBAAKCAQEAtest"))
        #expect(!result.sanitizedText.contains(highEntropy))
        #expect(result.sanitizedText.contains("Safe note: swift build --target EchoPlatform passes cleanly on line 42."))

        // Plain conversational prose triggers zero false-positive redactions.
        let cleanProse = SecretRedactor.redact("Let's refactor the EchoPresence window controller tomorrow at 10:30 AM.")
        #expect(cleanProse.didRedactSecrets == false)
        #expect(cleanProse.redactionCount == 0)
        #expect(cleanProse.sanitizedText == "Let's refactor the EchoPresence window controller tomorrow at 10:30 AM.")
    }

    @Test("AppContextProvider classifies coarse app categories and enforces PerceptionGate Tier 0 & denylist")
    func tier0AppContextProviderClassificationAndGate() async {
        let tcc = InMemoryPerceptionTCCProvider()
        let gate = PerceptionGate(tccProvider: tcc)
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(
                bundleIdentifier: "com.apple.dt.Xcode",
                localizedName: "Xcode",
                processIdentifier: 101
            )
        )
        let provider = AppContextProvider(perceptionGate: gate, frontmostAppProvider: frontmost)

        // Default-off blocks Tier 0.
        let disabledOutcome = await provider.readCurrentContext()
        if case .blocked(let decision) = disabledOutcome {
            #expect(decision.blockReason == .tierDisabled(.tier0AppMetadata))
        } else {
            Issue.record("Expected Tier 0 disabled block")
        }

        // Enabling Tier 0 classifies Xcode, Chrome, Slack, and blocks Keychain Access.
        gate.updatePolicy(PerceptionTierPolicy(isTier0Enabled: true))
        let devOutcome = await provider.readCurrentContext()
        if case .captured(let snapshot) = devOutcome {
            #expect(snapshot.category == .development)
            #expect(snapshot.applicationName == "Xcode")
            #expect(snapshot.bundleIdentifier == "com.apple.dt.xcode")
        } else {
            Issue.record("Expected Xcode capture")
        }

        frontmost.setFrontmostApp(FrontmostAppDescriptor(bundleIdentifier: nil, localizedName: "Slack", processIdentifier: 102))
        if case .captured(let snapshot) = await provider.readCurrentContext() {
            #expect(snapshot.category == .communication)
        } else {
            Issue.record("Expected fallback Slack classification")
        }

        frontmost.setFrontmostApp(FrontmostAppDescriptor(bundleIdentifier: "com.apple.keychainaccess", localizedName: "Keychain Access", processIdentifier: 103))
        if case .blocked(let decision) = await provider.readCurrentContext() {
            #expect(decision.blockReason == .denylistedApplication(bundleIdentifier: "com.apple.keychainaccess"))
        } else {
            Issue.record("Expected Keychain block on Tier 0")
        }
    }

    @Test("AXContextReader enforces PerceptionGate, private-tab title abort before selection, timeout guard, char caps, and SecretRedactor")
    func tier1AXContextReaderGuardsRedactsAndTimesOutCleanly() async {
        let tcc = InMemoryPerceptionTCCProvider(accessibilityStatus: .denied)
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(isTier0Enabled: true, isTier1AccessibilityEnabled: true),
            tccProvider: tcc
        )
        let frontmost = MockFrontmostAppProvider(
            initialApp: FrontmostAppDescriptor(
                bundleIdentifier: "com.apple.keychainaccess",
                localizedName: "Keychain Access",
                processIdentifier: 201
            )
        )
        let querier = MockAXElementQuerier(
            windowTitle: "Secrets",
            selectedText: "sensitive value"
        )
        let reader = AXContextReader(
            configuration: AXContextConfiguration(
                maxWindowTitleCharacters: 40,
                maxSelectedTextCharacters: 200,
                readTimeoutSeconds: 0.08
            ),
            perceptionGate: gate,
            frontmostAppProvider: frontmost,
            axQuerier: querier
        )

        // 1. Denylisted app never invokes AXElementQuerying at all.
        if case .blocked = await reader.captureFocusedContext() {
            #expect(querier.titleReadCount == 0)
            #expect(querier.selectionReadCount == 0)
        } else {
            Issue.record("Expected denylisted block")
        }

        // 2. Denied TCC fails cleanly without querying AXElement.
        frontmost.setFrontmostApp(FrontmostAppDescriptor(bundleIdentifier: "com.microsoft.VSCode", localizedName: "Code", processIdentifier: 202))
        if case .blocked(let decision) = await reader.captureFocusedContext() {
            if case .permissionDenied = decision.blockReason {
                // expected
            } else {
                Issue.record("Expected permissionDenied")
            }
            #expect(querier.titleReadCount == 0)
        } else {
            Issue.record("Expected TCC block")
        }

        // 3. Grant TCC + set Chrome Incognito window -> reads title, detects private window, aborts BEFORE selection read!
        tcc.setStatus(.granted, for: .tier1AccessibilityText)
        frontmost.setFrontmostApp(FrontmostAppDescriptor(bundleIdentifier: "com.google.Chrome", localizedName: "Google Chrome", processIdentifier: 203))
        querier.windowTitle = "Bank Login (Incognito)"
        if case .blocked(let decision) = await reader.captureFocusedContext() {
            if case .privateWindowDetected = decision.blockReason {
                #expect(querier.titleReadCount == 1)
                #expect(querier.selectionReadCount == 0)
            } else {
                Issue.record("Expected privateWindowDetected")
            }
        } else {
            Issue.record("Expected Incognito block")
        }

        // 4. Slow/hung AX target triggers read timeout cleanly without hanging ECHO.
        frontmost.setFrontmostApp(FrontmostAppDescriptor(bundleIdentifier: "com.microsoft.VSCode", localizedName: "Code", processIdentifier: 204))
        querier.windowTitle = "app.swift"
        querier.simulatedDelayNs = 400_000_000
        let timedOutOutcome = await reader.captureFocusedContext()
        #expect(timedOutOutcome == .timedOut)

        // 5. Fast valid AX read caps characters and scrubs embedded secrets from BOTH title and selection.
        querier.simulatedDelayNs = 0
        let leakedKey = "sk-" + "proj-SecretKey998877665544332211"
        querier.windowTitle = "Editing config with Bearer abcdef1234567890 and extra long suffix past limit"
        querier.selectedText = "api_key=\(leakedKey)\n" + String(repeating: "a", count: 350)

        if case .captured(let snapshot) = await reader.captureFocusedContext() {
            #expect(snapshot.appCategory == .development)
            #expect((snapshot.windowTitle?.count ?? 0) <= 50)
            #expect((snapshot.selectedText?.count ?? 0) <= 220)
            #expect(snapshot.redactionCount >= 2)
            #expect(snapshot.selectedText?.contains(leakedKey) == false)
            #expect(snapshot.windowTitle?.contains("abcdef1234567890") == false)
        } else {
            Issue.record("Expected captured Tier 1 snapshot")
        }
    }
}
