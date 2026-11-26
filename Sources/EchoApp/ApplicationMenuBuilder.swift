import AppKit

/// Constructs the native macOS application menu bar for ECHO.
@MainActor
public struct ApplicationMenuBuilder {
    public init() {}

    public func buildMainMenu(appName: String, target: AnyObject? = NSApp) -> NSMenu {
        let mainMenu = NSMenu(title: "MainMenu")

        let appMenuItem = NSMenuItem(title: appName, action: nil, keyEquivalent: "")
        let appSubmenu = NSMenu(title: appName)

        let aboutItem = NSMenuItem(
            title: "About \(appName)",
            action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: ""
        )
        aboutItem.target = target
        appSubmenu.addItem(aboutItem)

        appSubmenu.addItem(.separator())

        let hideItem = NSMenuItem(
            title: "Hide \(appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        hideItem.target = target
        appSubmenu.addItem(hideItem)

        let hideOthersItem = NSMenuItem(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        hideOthersItem.target = target
        appSubmenu.addItem(hideOthersItem)

        let showAllItem = NSMenuItem(
            title: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        showAllItem.target = target
        appSubmenu.addItem(showAllItem)

        appSubmenu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quitItem.target = target
        appSubmenu.addItem(quitItem)

        appMenuItem.submenu = appSubmenu
        mainMenu.addItem(appMenuItem)

        return mainMenu
    }
}
