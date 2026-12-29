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

    public var isRulesPaused: Bool = false {
        didSet { updateStatusButtonAppearance() }
    }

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
            updateStatusButtonAppearance()
        }
    }

    private func updateStatusButtonAppearance() {
        guard let btn = statusItem?.button else { return }
        btn.alphaValue = isRulesPaused ? 0.45 : 1.0
        btn.toolTip = isRulesPaused ? "Vane (Rules Paused)" : "Vane"
    }

    /// Renders a bold, high-legibility 3-part monochrome template icon for 18×18pt menu bar display.
    public static func makeMenuBarIcon(style: MenuBarIconStyle) -> NSImage {
        if style == .arrow {
            let size = NSSize(width: 18, height: 18)
            let img = NSImage(size: size, flipped: false) { rect in
                let w = rect.width
                let h = rect.height
                func pt(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                    NSPoint(x: rect.minX + x * w, y: rect.minY + y * h)
                }

                NSColor.black.setFill()
                NSColor.black.setStroke()

                // 1. Crisp upward arrowhead (optical top at y = 0.92)
                let head = NSBezierPath()
                head.move(to: pt(0.50, 0.92))
                head.line(to: pt(0.32, 0.67))
                head.line(to: pt(0.50, 0.74))
                head.line(to: pt(0.68, 0.67))
                head.close()
                head.fill()

                // 2. Central open ring (stopped stems keep the interior crisp at 1x & 2x)
                let ringCenterY: CGFloat = 0.43
                let r = w * 0.165
                let ring = NSBezierPath(ovalIn: NSRect(
                    x: rect.midX - r,
                    y: rect.minY + h * ringCenterY - r,
                    width: r * 2,
                    height: r * 2
                ))
                ring.lineWidth = w * 0.115
                ring.stroke()

                // Short upper neck + lower tail stem
                let stem = NSBezierPath()
                stem.lineWidth = w * 0.11
                stem.lineCapStyle = .round
                stem.move(to: pt(0.50, 0.74))
                stem.line(to: pt(0.50, ringCenterY + 0.175))
                stem.move(to: pt(0.50, ringCenterY - 0.175))
                stem.line(to: pt(0.50, 0.09))
                stem.stroke()

                // 3. Single sweeping pair of symmetric routing wings (>= 2pt negative space)
                for sign in [-1.0 as CGFloat, 1.0 as CGFloat] {
                    let wing = NSBezierPath()
                    wing.lineWidth = w * 0.11
                    wing.lineCapStyle = .round
                    wing.move(to: pt(0.50 + sign * 0.24, 0.38))
                    wing.curve(
                        to: pt(0.50 + sign * 0.41, 0.61),
                        controlPoint1: pt(0.50 + sign * 0.36, 0.38),
                        controlPoint2: pt(0.50 + sign * 0.41, 0.49)
                    )
                    wing.stroke()
                }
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

        // Prominent resume banner when rules are paused
        if isRulesPaused {
            let paused = NSMenuItem(title: "Rules Paused — Resume", action: #selector(togglePauseClicked), keyEquivalent: "")
            paused.image = NSImage(systemSymbolName: "pause.circle", accessibilityDescription: nil)
            paused.target = self
            menu.addItem(paused)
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
