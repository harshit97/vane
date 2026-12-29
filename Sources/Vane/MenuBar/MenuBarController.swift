import AppKit
import Foundation
import VaneCore

@MainActor
public final class MenuBarController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private let configStore: ConfigStore
    private let browserService: BrowserService
    private var temporaryRevealTask: Task<Void, Never>?
    private var isMenuOpen: Bool = false
    private var pendingRemovalAfterMenuClose: Bool = false

    public var isRulesPaused: Bool = false

    public var onSelectPrimary: ((Destination) -> Void)?
    public var onDirectLaunchBrowser: ((Destination) -> Void)?
    public var onOpenClipboardPrimary: (() -> Void)?
    public var onOpenClipboardPrompt: (() -> Void)?
    public var onOpenSettings: (() -> Void)?
    public var onOpenHistory: (() -> Void)?
    public var onOpenLog: (() -> Void)?
    public var onPreviewPrompt: (() -> Void)?
    public var onTogglePause: (() -> Void)?

    public init(configStore: ConfigStore, browserService: BrowserService) {
        self.configStore = configStore
        self.browserService = browserService
        super.init()
        menu.delegate = self
        applyVisibility()
    }

    public func applyVisibility() {
        temporaryRevealTask?.cancel()
        temporaryRevealTask = nil
        pendingRemovalAfterMenuClose = false
        let cfg = configStore.config
        if cfg.showMenuBarIcon {
            ensureStatusItem(style: cfg.menuBarIconStyle)
        } else if isMenuOpen {
            pendingRemovalAfterMenuClose = true
        } else {
            removeStatusItem()
        }
    }

    /// Reveals a hidden menu bar icon for 5 seconds when user re-launches Vane.app.
    public func temporarilyReveal() {
        let cfg = configStore.config
        pendingRemovalAfterMenuClose = false
        ensureStatusItem(style: cfg.menuBarIconStyle)
        temporaryRevealTask?.cancel()
        if !cfg.showMenuBarIcon {
            temporaryRevealTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self, !Task.isCancelled else { return }
                guard !self.configStore.config.showMenuBarIcon else { return }
                if self.isMenuOpen {
                    self.pendingRemovalAfterMenuClose = true
                } else {
                    self.removeStatusItem()
                }
            }
        }
    }

    public func popUpMenu() {
        if statusItem == nil {
            temporarilyReveal()
        }
        statusItem?.button?.performClick(nil)
    }

    private func ensureStatusItem(style: MenuBarIconStyle) {
        let item: NSStatusItem
        if let existing = statusItem {
            item = existing
        } else {
            item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.menu = menu
            statusItem = item
        }
        if let btn = item.button {
            btn.image = Self.makeMenuBarIcon(style: style)
            btn.toolTip = "Vane"
        }
    }

    /// Renders a crisp monochrome template icon for the menu bar.
    public static func makeMenuBarIcon(style: MenuBarIconStyle) -> NSImage {
        if style == .arrow {
            let size = NSSize(width: 15, height: 15)
            let img = NSImage(size: size, flipped: false) { rect in
                let path = NSBezierPath()
                path.move(to: NSPoint(x: rect.width * 0.88, y: rect.height * 0.88))
                path.line(to: NSPoint(x: rect.width * 0.10, y: rect.height * 0.54))
                path.line(to: NSPoint(x: rect.width * 0.49, y: rect.height * 0.49))
                path.line(to: NSPoint(x: rect.width * 0.54, y: rect.height * 0.10))
                path.close()
                NSColor.black.setFill()
                path.fill()
                return true
            }
            img.isTemplate = true
            return img
        }
        let symbol = NSImage(systemSymbolName: style.sfSymbolName, accessibilityDescription: "Vane")
            ?? NSImage(size: NSSize(width: 15, height: 15))
        symbol.isTemplate = true
        return symbol
    }

    private func removeStatusItem() {
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    // MARK: - NSMenuDelegate (Lazy Rebuild)

    public func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let cfg = configStore.config

        // Default browser status banner if not set
        if !browserService.isDefaultBrowser() {
            let warn = NSMenuItem(title: "Set Vane as Default Browser…", action: #selector(setAsDefaultClicked), keyEquivalent: "")
            warn.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil)
            warn.target = self
            menu.addItem(warn)
            menu.addItem(.separator())
        }

        // Primary Browser section
        let header = NSMenuItem(title: "Primary Browser", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        // Prompt option
        let promptItem = NSMenuItem(title: "Prompt", action: #selector(selectPrimaryItem(_:)), keyEquivalent: "")
        promptItem.image = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
        promptItem.state = cfg.primaryDestination == .prompt ? .on : .off
        promptItem.target = self
        promptItem.representedObject = DestinationBox(.prompt)
        menu.addItem(promptItem)

        // Visible browsers/profiles/private destinations (+ Option-click alternate to launch directly)
        let targets = browserService.visibleTargets(config: cfg)
        for (idx, pair) in targets.enumerated() {
            let name = pair.entry.customName?.isEmpty == false ? pair.entry.customName! : pair.item.displayName
            let icon = browserService.icon(for: pair.item.destination, size: 16, showProfileBadge: cfg.prompt.showProfileBadge)
            let keyEq = idx < 9 ? "\(idx + 1)" : ""

            let selectItem = NSMenuItem(title: name, action: #selector(selectPrimaryItem(_:)), keyEquivalent: keyEq)
            selectItem.keyEquivalentModifierMask = []
            selectItem.image = icon
            selectItem.state = cfg.primaryDestination == pair.item.destination ? .on : .off
            selectItem.target = self
            selectItem.representedObject = DestinationBox(pair.item.destination)
            menu.addItem(selectItem)

            // Alternate item when Option is held: launch browser directly (Option+1..9)
            let launchItem = NSMenuItem(title: "Launch \(name)", action: #selector(launchBrowserItem(_:)), keyEquivalent: keyEq)
            launchItem.keyEquivalentModifierMask = [.option]
            launchItem.isAlternate = true
            launchItem.image = icon
            launchItem.target = self
            launchItem.representedObject = DestinationBox(pair.item.destination)
            menu.addItem(launchItem)
        }

        menu.addItem(.separator())

        // Clipboard actions
        let clipItem = NSMenuItem(title: "Open URL from Clipboard", action: #selector(openClipboardPrimaryClicked), keyEquivalent: "")
        clipItem.keyEquivalentModifierMask = []
        clipItem.target = self
        menu.addItem(clipItem)

        let clipPromptItem = NSMenuItem(title: "Open URL from Clipboard with Prompt", action: #selector(openClipboardPromptClicked), keyEquivalent: "")
        clipPromptItem.isAlternate = true
        clipPromptItem.keyEquivalentModifierMask = [.option]
        clipPromptItem.target = self
        menu.addItem(clipPromptItem)

        // History (when enabled)
        if cfg.advanced.storeHistory {
            let histItem = NSMenuItem(title: "History", action: #selector(openHistoryClicked), keyEquivalent: "")
            histItem.target = self
            menu.addItem(histItem)
        }

        // More submenu
        let moreSub = NSMenu()
        let logItem = NSMenuItem(title: "Routing Log…", action: #selector(openLogClicked), keyEquivalent: "")
        logItem.target = self
        moreSub.addItem(logItem)

        let previewItem = NSMenuItem(title: "Preview Prompt", action: #selector(previewPromptClicked), keyEquivalent: "")
        previewItem.target = self
        moreSub.addItem(previewItem)

        let pauseItem = NSMenuItem(title: isRulesPaused ? "Resume Rules" : "Pause Rules", action: #selector(togglePauseClicked), keyEquivalent: "")
        pauseItem.target = self
        moreSub.addItem(pauseItem)

        let moreItem = NSMenuItem(title: "More", action: nil, keyEquivalent: "")
        moreItem.submenu = moreSub
        menu.addItem(moreItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsClicked), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let quitItem = NSMenuItem(title: "Quit Vane", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    public func menuWillOpen(_ menu: NSMenu) {
        isMenuOpen = true
    }

    public func menuDidClose(_ menu: NSMenu) {
        isMenuOpen = false
        browserService.clearIconCache()
        if pendingRemovalAfterMenuClose {
            pendingRemovalAfterMenuClose = false
            if !configStore.config.showMenuBarIcon {
                removeStatusItem()
            }
        }
    }

    @objc private func setAsDefaultClicked() {
        browserService.requestSetAsDefaultBrowser { error in
            guard let error else { return }
            NSLog("Vane could not be set as default browser: %@", error.localizedDescription)
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not set Vane as default browser"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func selectPrimaryItem(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? DestinationBox else { return }
        onSelectPrimary?(box.destination)
    }

    @objc private func launchBrowserItem(_ sender: NSMenuItem) {
        guard let box = sender.representedObject as? DestinationBox else { return }
        onDirectLaunchBrowser?(box.destination)
    }

    @objc private func openClipboardPrimaryClicked() {
        onOpenClipboardPrimary?()
    }

    @objc private func openClipboardPromptClicked() {
        onOpenClipboardPrompt?()
    }

    @objc private func openHistoryClicked() {
        onOpenHistory?()
    }

    @objc private func openLogClicked() {
        onOpenLog?()
    }

    @objc private func previewPromptClicked() {
        onPreviewPrompt?()
    }

    @objc private func togglePauseClicked() {
        onTogglePause?()
    }

    @objc private func openSettingsClicked() {
        onOpenSettings?()
    }
}

public final class DestinationBox: NSObject {
    public let destination: Destination
    public init(_ destination: Destination) { self.destination = destination }
}
