import Foundation
import Testing
@testable import EchoPlatform

@Suite("Milestone M1 — Perception Security Gate, Denylist & Zero-Loop TCC Tests")
struct PerceptionGateM1Tests {
    @Test("All Perception tiers start disabled by default and never prompt TCC silently on evaluate()")
    func defaultOffAndZeroSilentPromptLoops() {
        let tcc = InMemoryPerceptionTCCProvider(
            accessibilityStatus: .denied,
            screenCaptureStatus: .denied,
            grantOnPromptTiers: [.tier1AccessibilityText, .tier2ScreenCapture]
        )
        let gate = PerceptionGate(tccProvider: tcc)

        #expect(gate.policy == .allDisabled)
        for tier in PerceptionTier.allCases {
            let decision = gate.evaluate(
                tier: tier,
                bundleIdentifier: "com.apple.TextEdit",
                windowTitleHint: "notes.txt"
            )
            #expect(decision.isAllowed == false)
            #expect(decision.blockReason == .tierDisabled(tier))
        }

        // Enable Tier 1 & Tier 2 while TCC remains denied -> repeated evaluate() returns actionable URL with 0 OS prompts.
        gate.updatePolicy(PerceptionTierPolicy(isTier0Enabled: true, isTier1AccessibilityEnabled: true, isTier2ScreenCaptureEnabled: true))
        for _ in 0..<5 {
            let d1 = gate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.apple.TextEdit")
            let d2 = gate.evaluate(tier: .tier2ScreenCapture, bundleIdentifier: "com.apple.TextEdit")
            #expect(d1.isAllowed == false)
            #expect(d2.isAllowed == false)
            #expect(d1.settingsURL == SystemPerceptionTCCProvider.accessibilitySettingsURL)
            #expect(d2.settingsURL == SystemPerceptionTCCProvider.screenCaptureSettingsURL)
        }
        #expect(tcc.requestCount(for: .tier1AccessibilityText) == 0)
        #expect(tcc.requestCount(for: .tier2ScreenCapture) == 0)

        // Explicit user-triggered prompt invokes requestAccess once without repeating automatically.
        #expect(gate.requestPermissionIfUserTriggered(for: .tier1AccessibilityText) == .granted)
        #expect(gate.requestPermissionIfUserTriggered(for: .tier2ScreenCapture) == .granted)
        #expect(tcc.requestCount(for: .tier1AccessibilityText) == 1)
        #expect(tcc.requestCount(for: .tier2ScreenCapture) == 1)

        // With opt-in enabled and TCC granted on non-sensitive app, evaluate() allows access.
        #expect(gate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.apple.TextEdit").isAllowed == true)
        #expect(gate.evaluate(tier: .tier2ScreenCapture, bundleIdentifier: "com.apple.TextEdit").isAllowed == true)
    }

    @Test("Denylist enforces 0% leakage for Keychain, password managers, banking apps, private windows, and custom bundle IDs")
    func denylistAndPrivateWindowsZeroLeakage() {
        let tcc = InMemoryPerceptionTCCProvider(
            accessibilityStatus: .granted,
            screenCaptureStatus: .granted
        )
        let gate = PerceptionGate(
            policy: PerceptionTierPolicy(
                isTier0Enabled: true,
                isTier1AccessibilityEnabled: true,
                isTier2ScreenCaptureEnabled: true
            ),
            denylist: PerceptionDenylist(customBundleIDs: ["  COM.MyBank.Desktop  "]),
            tccProvider: tcc
        )

        let blockedBundles = [
            "com.apple.keychainaccess",
            "COM.APPLE.PASSWORDS",
            "com.1password.1password",
            "com.agilebits.onepassword7",
            "com.bitwarden.desktop",
            "com.lastpass.LastPass",
            "org.keepassxc.keepassxc",
            "com.dashlane.Dashlane",
            "com.apple.systempreferences",
            "org.torproject.torbrowser",
            "com.intuit.quicken",
            "com.mybank.desktop"
        ]

        for bundle in blockedBundles {
            for tier in PerceptionTier.allCases {
                let decision = gate.evaluate(tier: tier, bundleIdentifier: bundle)
                #expect(decision.isAllowed == false)
                if case .denylistedApplication = decision.blockReason {
                    // expected
                } else {
                    Issue.record("Expected denylistedApplication block for \(bundle)")
                }
            }
        }

        // Private / Incognito browser windows are blocked across all tiers even on ordinary browser bundle IDs.
        let privateTitles = [
            "Safari — Private Browsing",
            "Account Login (Incognito)",
            "Bank Statement - Microsoft Edge InPrivate",
            "Firefox Private Window"
        ]
        for title in privateTitles {
            for tier in PerceptionTier.allCases {
                let decision = gate.evaluate(tier: tier, bundleIdentifier: "com.apple.Safari", windowTitleHint: title)
                #expect(decision.isAllowed == false)
                if case .privateWindowDetected = decision.blockReason {
                    // expected
                } else {
                    Issue.record("Expected privateWindowDetected block for '\(title)'")
                }
            }
        }

        // Removing custom bundle ID restores access for that app while built-in denylist stays locked.
        gate.updateCustomDenylist([])
        #expect(gate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.mybank.desktop").isAllowed == true)
        #expect(gate.evaluate(tier: .tier1AccessibilityText, bundleIdentifier: "com.apple.keychainaccess").isAllowed == false)
    }
}
