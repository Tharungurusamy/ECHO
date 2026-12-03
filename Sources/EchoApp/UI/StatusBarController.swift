import AppKit
import EchoPresence

/// Abstraction over `NSStatusItem` allowing `StatusBarController` menu and state logic
/// to be tested deterministically without live WindowServer menu bar side effects.
@MainActor
public protocol StatusItemProviding: AnyObject {
    var menu: NSMenu? { get set }
    var isVisible: Bool { get set }
    func configureButton(title: String, systemSymbolName: String?, accessibilityDescription: String)
    func invalidate()
}

/// Live `NSStatusBar` adapter backed by `NSStatusBar.system`.
@MainActor
public final class SystemStatusItemAdapter: StatusItemProviding {
    private var statusItem: NSStatusItem?

    public var menu: NSMenu? {
        get { statusItem?.menu }
        set { statusItem?.menu = newValue }
    }

    public var isVisible: Bool {
        get { statusItem?.isVisible ?? false }
        set { statusItem?.isVisible = newValue }
    }

    public init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    }

    public func configureButton(
        title: String,
        systemSymbolName: String?,
        accessibilityDescription: String
    ) {
        guard let button = statusItem?.button else { return }
        if let systemSymbolName,
           let image = NSImage(systemSymbolName: systemSymbolName, accessibilityDescription: accessibilityDescription) {
            image.isTemplate = true
            button.image = image
            button.title = ""
            button.imagePosition = .imageOnly
        } else {
            button.image = nil
            button.title = title
        }
        button.toolTip = accessibilityDescription
        button.setAccessibilityLabel(accessibilityDescription)
    }

    public func invalidate() {
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }
}

/// Snapshot of runtime states displayed in ECHO's menu bar tray menu.
public struct StatusBarStateSnapshot: Equatable, Sendable {
    public let presenceMode: PresenceMode
    public let isWindowVisible: Bool
    public let settings: EchoSettings
    public let pendingReviewCount: Int
    public let isDegradedMemoryStore: Bool
    public let isReviewQueueAtCapacity: Bool
    public let activePosture: BehaviorPostureDirective
    public let activeExpressionSession: BehaviorExpressionSessionState
    public let isGreetingActive: Bool

    public init(
        presenceMode: PresenceMode,
        isWindowVisible: Bool,
        settings: EchoSettings,
        pendingReviewCount: Int,
        isDegradedMemoryStore: Bool,
        isReviewQueueAtCapacity: Bool,
        activePosture: BehaviorPostureDirective = .neutral,
        activeExpressionSession: BehaviorExpressionSessionState = .none,
        isGreetingActive: Bool = false
    ) {
        self.presenceMode = presenceMode
        self.isWindowVisible = isWindowVisible
        self.settings = settings
        self.pendingReviewCount = pendingReviewCount
        self.isDegradedMemoryStore = isDegradedMemoryStore
        self.isReviewQueueAtCapacity = isReviewQueueAtCapacity
        self.activePosture = activePosture
        self.activeExpressionSession = activeExpressionSession
        self.isGreetingActive = isGreetingActive
    }
}

/// Native macOS menu bar tray controller keeping ECHO accessible even in `.accessory` (menu bar-only) mode.
@MainActor
public final class StatusBarController: NSObject, NSMenuDelegate {
    public enum MenuTag: Int {
        case statusHeader = 100
        case storeHealthHeader = 101
        case toggleVisibility = 102
        case toggleAutonomous = 103
        case repositionDefault = 104
        case personalitySubmenu = 105
        case windowLevelSubmenu = 106
        case toggleActivityMonitoring = 107
        case toggleAutomaticMemory = 108
        case toggleMenuBarOnly = 109
        case openSettings = 110
        case openMemoryReview = 111
        case quit = 112
        case previewAnimationSubmenu = 113
    }

    public struct Handlers {
        public let stateProvider: () -> StatusBarStateSnapshot
        public let onToggleVisibility: () -> Void
        public let onToggleAutonomous: () -> Void
        public let onRepositionToDefault: () -> Void
        public let onSelectPersonalityPreset: (PersonalityPreset) -> Void
        public let onSelectWindowLevel: (DesktopWindowLevel) -> Void
        public let onPreviewAnimation: (AnimationPreviewPreset) -> Void
        public let onToggleActivityMonitoring: () -> Void
        public let onToggleAutomaticMemory: () -> Void
        public let onToggleMenuBarOnly: () -> Void
        public let onOpenSettings: () -> Void
        public let onOpenMemoryReview: () -> Void
        public let onQuit: () -> Void

        public init(
            stateProvider: @escaping () -> StatusBarStateSnapshot,
            onToggleVisibility: @escaping () -> Void,
            onToggleAutonomous: @escaping () -> Void,
            onRepositionToDefault: @escaping () -> Void,
            onSelectPersonalityPreset: @escaping (PersonalityPreset) -> Void,
            onSelectWindowLevel: @escaping (DesktopWindowLevel) -> Void,
            onPreviewAnimation: @escaping (AnimationPreviewPreset) -> Void = { _ in },
            onToggleActivityMonitoring: @escaping () -> Void,
            onToggleAutomaticMemory: @escaping () -> Void,
            onToggleMenuBarOnly: @escaping () -> Void,
            onOpenSettings: @escaping () -> Void,
            onOpenMemoryReview: @escaping () -> Void,
            onQuit: @escaping () -> Void
        ) {
            self.stateProvider = stateProvider
            self.onToggleVisibility = onToggleVisibility
            self.onToggleAutonomous = onToggleAutonomous
            self.onRepositionToDefault = onRepositionToDefault
            self.onSelectPersonalityPreset = onSelectPersonalityPreset
            self.onSelectWindowLevel = onSelectWindowLevel
            self.onPreviewAnimation = onPreviewAnimation
            self.onToggleActivityMonitoring = onToggleActivityMonitoring
            self.onToggleAutomaticMemory = onToggleAutomaticMemory
            self.onToggleMenuBarOnly = onToggleMenuBarOnly
            self.onOpenSettings = onOpenSettings
            self.onOpenMemoryReview = onOpenMemoryReview
            self.onQuit = onQuit
        }
    }

    public let statusItem: any StatusItemProviding
    public let menu: NSMenu

    private let handlers: Handlers

    private var statusHeaderItem: NSMenuItem!
    private var storeHealthItem: NSMenuItem!
    private var toggleVisibilityItem: NSMenuItem!
    private var toggleAutonomousItem: NSMenuItem!
    private var toggleActivityItem: NSMenuItem!
    private var toggleMemoryCaptureItem: NSMenuItem!
    private var toggleMenuBarOnlyItem: NSMenuItem!
    private var openReviewItem: NSMenuItem!
    private var presetItems: [PersonalityPreset: NSMenuItem] = [:]
    private var windowLevelItems: [DesktopWindowLevel: NSMenuItem] = [:]
    private var previewItems: [AnimationPreviewPreset: NSMenuItem] = [:]

    public init(
        statusItem: any StatusItemProviding = SystemStatusItemAdapter(),
        handlers: Handlers
    ) {
        self.statusItem = statusItem
        self.handlers = handlers
        self.menu = NSMenu(title: "ECHO")
        super.init()

        statusItem.configureButton(
            title: "ECHO",
            systemSymbolName: "sparkles",
            accessibilityDescription: "ECHO Desktop Companion"
        )
        buildMenu()
        menu.delegate = self
        statusItem.menu = menu
        statusItem.isVisible = true
        refresh()
    }

    public func refresh() {
        let snapshot = handlers.stateProvider()
        let modeLabel = snapshot.presenceMode.rawValue.capitalized
        let visibleLabel = snapshot.isWindowVisible ? "Visible" : "Hidden"
        statusHeaderItem.title = "ECHO · \(modeLabel) (\(visibleLabel))"

        if snapshot.isDegradedMemoryStore {
            storeHealthItem.isHidden = false
            storeHealthItem.title = "Warning: Ephemeral Memory Mode"
        } else if snapshot.isReviewQueueAtCapacity {
            storeHealthItem.isHidden = false
            storeHealthItem.title = "Review Queue Full (\(snapshot.pendingReviewCount) Pending)"
        } else {
            storeHealthItem.isHidden = true
        }

        toggleVisibilityItem.title = snapshot.isWindowVisible ? "Hide ECHO" : "Show ECHO"
        toggleAutonomousItem.title = snapshot.settings.isAutonomousBehaviorEnabled
            ? "Pause Autonomous Movement"
            : "Resume Autonomous Movement"

        for (preset, item) in presetItems {
            item.state = (snapshot.settings.personalityPreset == preset) ? .on : .off
        }
        for (level, item) in windowLevelItems {
            item.state = (snapshot.settings.windowLevel == level) ? .on : .off
        }
        let previewAllowed = snapshot.isWindowVisible && snapshot.presenceMode != .paused
        for (preview, item) in previewItems {
            item.isEnabled = previewAllowed
            item.state = isPreviewActive(preview, in: snapshot) ? .on : .off
        }

        toggleActivityItem.state = snapshot.settings.isActivityMonitoringEnabled ? .on : .off
        toggleMemoryCaptureItem.state = snapshot.settings.allowsAutomaticMemoryProcessing ? .on : .off
        toggleMenuBarOnlyItem.state = snapshot.settings.menuBarOnlyMode ? .on : .off

        if snapshot.pendingReviewCount > 0 {
            openReviewItem.title = "Memory & Review (\(snapshot.pendingReviewCount) Pending)…"
        } else {
            openReviewItem.title = "Memory & Review…"
        }
    }

    public func shutdown() {
        statusItem.invalidate()
    }

    public func menuNeedsUpdate(_ menu: NSMenu) {
        refresh()
    }

    // MARK: - Menu Construction & Actions

    private func buildMenu() {
        statusHeaderItem = NSMenuItem(title: "ECHO", action: nil, keyEquivalent: "")
        statusHeaderItem.isEnabled = false
        statusHeaderItem.tag = MenuTag.statusHeader.rawValue
        menu.addItem(statusHeaderItem)

        storeHealthItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        storeHealthItem.isEnabled = false
        storeHealthItem.isHidden = true
        storeHealthItem.tag = MenuTag.storeHealthHeader.rawValue
        menu.addItem(storeHealthItem)

        menu.addItem(.separator())

        toggleVisibilityItem = makeItem(
            title: "Hide ECHO",
            action: #selector(handleToggleVisibility),
            tag: .toggleVisibility
        )
        menu.addItem(toggleVisibilityItem)

        toggleAutonomousItem = makeItem(
            title: "Pause Autonomous Movement",
            action: #selector(handleToggleAutonomous),
            tag: .toggleAutonomous
        )
        menu.addItem(toggleAutonomousItem)

        let repositionItem = makeItem(
            title: "Reposition to Default",
            action: #selector(handleRepositionDefault),
            tag: .repositionDefault
        )
        menu.addItem(repositionItem)

        menu.addItem(.separator())

        let personalityRoot = NSMenuItem(title: "Personality", action: nil, keyEquivalent: "")
        personalityRoot.tag = MenuTag.personalitySubmenu.rawValue
        let personalityMenu = NSMenu(title: "Personality")
        for preset in PersonalityPreset.allCases {
            let item = NSMenuItem(
                title: preset.profile.name,
                action: #selector(handleSelectPreset(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preset.rawValue
            presetItems[preset] = item
            personalityMenu.addItem(item)
        }
        personalityRoot.submenu = personalityMenu
        menu.addItem(personalityRoot)

        let levelRoot = NSMenuItem(title: "Window Level", action: nil, keyEquivalent: "")
        levelRoot.tag = MenuTag.windowLevelSubmenu.rawValue
        let levelMenu = NSMenu(title: "Window Level")
        for level in DesktopWindowLevel.allCases {
            let item = NSMenuItem(
                title: level.rawValue.capitalized,
                action: #selector(handleSelectWindowLevel(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = level.rawValue
            windowLevelItems[level] = item
            levelMenu.addItem(item)
        }
        levelRoot.submenu = levelMenu
        menu.addItem(levelRoot)

        let previewRoot = NSMenuItem(title: "Preview Animation", action: nil, keyEquivalent: "")
        previewRoot.tag = MenuTag.previewAnimationSubmenu.rawValue
        let previewMenu = NSMenu(title: "Preview Animation")
        previewMenu.autoenablesItems = false
        for preview in AnimationPreviewPreset.allCases {
            let item = NSMenuItem(
                title: preview.rawValue,
                action: #selector(handlePreviewAnimation(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = preview.rawValue
            previewItems[preview] = item
            previewMenu.addItem(item)
        }
        previewRoot.submenu = previewMenu
        menu.addItem(previewRoot)

        toggleActivityItem = makeItem(
            title: "Activity Awareness",
            action: #selector(handleToggleActivity),
            tag: .toggleActivityMonitoring
        )
        menu.addItem(toggleActivityItem)

        toggleMemoryCaptureItem = makeItem(
            title: "Automatic Memory Capture",
            action: #selector(handleToggleAutomaticMemory),
            tag: .toggleAutomaticMemory
        )
        menu.addItem(toggleMemoryCaptureItem)

        toggleMenuBarOnlyItem = makeItem(
            title: "Menu Bar Only (Hide Dock Icon)",
            action: #selector(handleToggleMenuBarOnly),
            tag: .toggleMenuBarOnly
        )
        menu.addItem(toggleMenuBarOnlyItem)

        menu.addItem(.separator())

        let settingsItem = makeItem(
            title: "Settings…",
            action: #selector(handleOpenSettings),
            keyEquivalent: ",",
            tag: .openSettings
        )
        menu.addItem(settingsItem)

        openReviewItem = makeItem(
            title: "Memory & Review…",
            action: #selector(handleOpenMemoryReview),
            tag: .openMemoryReview
        )
        menu.addItem(openReviewItem)

        menu.addItem(.separator())

        let quitItem = makeItem(
            title: "Quit ECHO",
            action: #selector(handleQuit),
            keyEquivalent: "q",
            tag: .quit
        )
        menu.addItem(quitItem)
    }

    private func makeItem(
        title: String,
        action: Selector,
        keyEquivalent: String = "",
        tag: MenuTag
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.tag = tag.rawValue
        return item
    }

    @objc private func handleToggleVisibility() {
        handlers.onToggleVisibility()
        refresh()
    }

    @objc private func handleToggleAutonomous() {
        handlers.onToggleAutonomous()
        refresh()
    }

    @objc private func handleRepositionDefault() {
        handlers.onRepositionToDefault()
        refresh()
    }

    @objc private func handleSelectPreset(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preset = PersonalityPreset(rawValue: raw) else {
            return
        }
        handlers.onSelectPersonalityPreset(preset)
        refresh()
    }

    @objc private func handleSelectWindowLevel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let level = DesktopWindowLevel(rawValue: raw) else {
            return
        }
        handlers.onSelectWindowLevel(level)
        refresh()
    }

    @objc private func handlePreviewAnimation(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let preview = AnimationPreviewPreset(rawValue: raw) else {
            return
        }
        handlers.onPreviewAnimation(preview)
        refresh()
    }

    private func isPreviewActive(_ preview: AnimationPreviewPreset, in snapshot: StatusBarStateSnapshot) -> Bool {
        if snapshot.isGreetingActive {
            return preview == .greet
        }
        switch snapshot.activeExpressionSession {
        case .listening:
            return preview == .listen
        case .thinking:
            return preview == .think
        case .talking:
            return preview == .talkCalm || preview == .talkEnergetic
        case .none:
            switch snapshot.activePosture {
            case .neutral:
                return preview == .idle
            case .sitting:
                return preview == .sit
            case .sleeping:
                return preview == .sleep
            }
        }
    }

    @objc private func handleToggleActivity() {
        handlers.onToggleActivityMonitoring()
        refresh()
    }

    @objc private func handleToggleAutomaticMemory() {
        handlers.onToggleAutomaticMemory()
        refresh()
    }

    @objc private func handleToggleMenuBarOnly() {
        handlers.onToggleMenuBarOnly()
        refresh()
    }

    @objc private func handleOpenSettings() {
        handlers.onOpenSettings()
    }

    @objc private func handleOpenMemoryReview() {
        handlers.onOpenMemoryReview()
    }

    @objc private func handleQuit() {
        handlers.onQuit()
    }
}
