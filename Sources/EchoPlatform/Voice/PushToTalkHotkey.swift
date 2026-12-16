import Carbon
import Foundation

/// Hotkey combination descriptor for push-to-talk activation (`PHASE-L L1`).
public struct HotkeyCombo: Equatable, Sendable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32
    public let displayLabel: String

    /// Default global push-to-talk shortcut (`Option + Space`, registered via Carbon without CGEventTap TCC).
    public static let optionSpace = HotkeyCombo(
        keyCode: UInt32(kVK_Space),
        carbonModifiers: UInt32(optionKey),
        displayLabel: "⌥Space"
    )

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayLabel: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayLabel = displayLabel
    }
}

/// Testable abstraction over push-to-talk global hotkey registration (`EchoPlatform`).
@MainActor
public protocol PushToTalkHotkeyManaging: AnyObject {
    var isRegistered: Bool { get }
    @discardableResult
    func register(
        combo: HotkeyCombo,
        onPressed: @escaping @MainActor () -> Void,
        onReleased: @escaping @MainActor () -> Void
    ) -> Bool
    func unregister()
}

/// Registers a system hotkey using `Carbon.HIToolbox` (`RegisterEventHotKey`) without `CGEventTap` TCC prompts.
@MainActor
public final class CarbonPushToTalkHotkey: PushToTalkHotkeyManaging {
    public private(set) var isRegistered: Bool = false

    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var onPressed: (@MainActor () -> Void)?
    private var onReleased: (@MainActor () -> Void)?

    private static let signature: OSType = 0x4543_484F // 'ECHO'
    private static let hotKeyID: UInt32 = 1

    public init() {}

    isolated deinit {
        unregister()
    }

    @discardableResult
    public func register(
        combo: HotkeyCombo = .optionSpace,
        onPressed: @escaping @MainActor () -> Void,
        onReleased: @escaping @MainActor () -> Void = {}
    ) -> Bool {
        unregister()

        self.onPressed = onPressed
        self.onReleased = onReleased

        var eventTypes = [
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyPressed)
            ),
            EventTypeSpec(
                eventClass: OSType(kEventClassKeyboard),
                eventKind: UInt32(kEventHotKeyReleased)
            ),
        ]

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?
        let installStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData in
                guard let userData, let eventRef else { return noErr }
                let kind = GetEventKind(eventRef)
                let instance = Unmanaged<CarbonPushToTalkHotkey>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    if kind == UInt32(kEventHotKeyPressed) {
                        instance.onPressed?()
                    } else if kind == UInt32(kEventHotKeyReleased) {
                        instance.onReleased?()
                    }
                }
                return noErr
            },
            eventTypes.count,
            &eventTypes,
            selfPtr,
            &handlerRef
        )
        guard installStatus == noErr else {
            return false
        }

        let hkID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyID)
        var createdRef: EventHotKeyRef?
        let registerStatus = RegisterEventHotKey(
            combo.keyCode,
            combo.carbonModifiers,
            hkID,
            GetApplicationEventTarget(),
            0,
            &createdRef
        )
        guard registerStatus == noErr, let createdRef else {
            if let handlerRef {
                RemoveEventHandler(handlerRef)
            }
            return false
        }

        self.eventHandlerRef = handlerRef
        self.hotKeyRef = createdRef
        self.isRegistered = true
        return true
    }

    public func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
        onPressed = nil
        onReleased = nil
        isRegistered = false
    }
}

/// Deterministic in-memory push-to-talk hotkey fake for `EchoAppTests`.
@MainActor
public final class InMemoryPushToTalkHotkey: PushToTalkHotkeyManaging {
    public private(set) var isRegistered: Bool = false
    public private(set) var registeredCombo: HotkeyCombo?
    private var onPressed: (@MainActor () -> Void)?
    private var onReleased: (@MainActor () -> Void)?

    public init() {}

    @discardableResult
    public func register(
        combo: HotkeyCombo = .optionSpace,
        onPressed: @escaping @MainActor () -> Void,
        onReleased: @escaping @MainActor () -> Void = {}
    ) -> Bool {
        registeredCombo = combo
        self.onPressed = onPressed
        self.onReleased = onReleased
        isRegistered = true
        return true
    }

    public func unregister() {
        isRegistered = false
        onPressed = nil
        onReleased = nil
    }

    public func simulatePress() {
        onPressed?()
    }

    public func simulateRelease() {
        onReleased?()
    }
}
