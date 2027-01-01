import AppKit
import Foundation
import VaneCore

@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    public enum Tab: String, CaseIterable {
        case general
        case browsers
        case apps
        case prompt
        case rules
        case advanced

        var title: String {
            switch self {
            case .general: return "General"
            case .browsers: return "Browsers"
            case .apps: return "Apps"
            case .prompt: return "Prompt"
            case .rules: return "Rules"
            case .advanced: return "Advanced"
            }
        }

        var symbolName: String {
            switch self {
            case .general: return "gearshape"
            case .browsers: return "globe"
            case .apps: return "app.badge.checkmark"
            case .prompt: return "list.bullet"
            case .rules: return "arrow.triangle.branch"
            case .advanced: return "gearshape.2"
            }
        }

        var toolbarID: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier("vane.settings.\(rawValue)")
        }

        var preferredHeight: CGFloat {
            switch self {
            case .general: return 240
            case .browsers: return 296
            case .apps: return 400
            case .prompt: return 250
            case .rules: return 460
            case .advanced: return 406
            }
        }
    }

    private let configStore: ConfigStore
    private let browserService: BrowserService
    private let hotkeyManager: GlobalHotkeyManager?
    private let onPreviewPrompt: () -> Void
    public var onClose: (() -> Void)?

    private var currentTab: Tab = .browsers
    private let containerView = NSView()
    private var activeSheet: NSWindowController?
    private var rulesTableStack: NSStackView?
    /// The config the current pane shows, so edits made in this window don't rebuild it and drop keyboard focus.
    private var renderedConfig: VaneConfig

    public init(
        configStore: ConfigStore,
        browserService: BrowserService,
        hotkeyManager: GlobalHotkeyManager? = nil,
        initialTab: Tab = .browsers,
        onPreviewPrompt: @escaping () -> Void
    ) {
        self.configStore = configStore
        self.browserService = browserService
        self.hotkeyManager = hotkeyManager
        self.onPreviewPrompt = onPreviewPrompt
        self.currentTab = initialTab
        self.renderedConfig = configStore.config

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: initialTab.preferredHeight),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.toolbarStyle = .preference
        window.title = initialTab.title
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let toolbar = NSToolbar(identifier: "VaneSettingsToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = initialTab.toolbarID
        window.toolbar = toolbar

        containerView.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = containerView
        selectTab(initialTab, animate: false)
    }

    private func currentScrollView() -> NSScrollView? {
        if let direct = containerView.subviews.first as? NSScrollView {
            return direct
        }
        return containerView.subviews.first?.subviews.compactMap { $0 as? NSScrollView }.first
    }

    private func updateConfig(_ transform: (inout VaneConfig) -> Void) {
        configStore.update(transform)
        transform(&renderedConfig)
    }

    public func refreshIfConfigChanged() {
        guard configStore.config != renderedConfig else { return }
        reloadCurrentTab()
    }

    public func reloadCurrentTab() {
        guard window?.isVisible == true, activeSheet == nil else { return }
        let savedOrigin = currentScrollView()?.contentView.bounds.origin
        selectTab(currentTab, animate: false)
        if let savedOrigin, let scroll = currentScrollView() {
            scroll.documentView?.layoutSubtreeIfNeeded()
            scroll.contentView.scroll(to: savedOrigin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    required init?(coder: NSCoder) { nil }

    public func windowWillClose(_ notification: Notification) {
        // Explicitly release subviews, toolbar, & active sheets so RAM returns immediately to idle baseline
        activeSheet = nil
        rulesTableStack = nil
        for sub in containerView.subviews {
            sub.removeFromSuperview()
        }
        window?.toolbar = nil
        window?.contentView = nil
        window?.delegate = nil
        onClose?()
    }

    // MARK: - NSToolbarDelegate

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Tab.allCases.map(\.toolbarID)
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Tab.allCases.map(\.toolbarID)
    }

    public func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        Tab.allCases.map(\.toolbarID)
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let tab = Tab.allCases.first(where: { $0.toolbarID == itemIdentifier }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = tab.title
        item.image = NSImage(systemSymbolName: tab.symbolName, accessibilityDescription: tab.title)
        item.target = self
        item.action = #selector(toolbarTabClicked(_:))
        return item
    }

    @objc private func toolbarTabClicked(_ sender: NSToolbarItem) {
        guard let tab = Tab.allCases.first(where: { $0.toolbarID == sender.itemIdentifier }) else { return }
        selectTab(tab, animate: true)
    }

    public func selectTab(_ tab: Tab, animate: Bool) {
        currentTab = tab
        renderedConfig = configStore.config
        window?.title = tab.title
        window?.toolbar?.selectedItemIdentifier = tab.toolbarID

        for sub in containerView.subviews {
            sub.removeFromSuperview()
        }
        rulesTableStack = nil

        let paneView: NSView
        switch tab {
        case .general: paneView = buildGeneralPane()
        case .browsers: paneView = buildBrowsersPane()
        case .apps: paneView = buildAppsPane()
        case .prompt: paneView = buildPromptPane()
        case .rules: paneView = buildRulesPane()
        case .advanced: paneView = buildAdvancedPane()
        }

        paneView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(paneView)
        NSLayoutConstraint.activate([
            paneView.topAnchor.constraint(equalTo: containerView.topAnchor),
            paneView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),
            paneView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            paneView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)
        ])

        if let win = window {
            var frame = win.frame
            let targetContentSize = NSSize(width: 540, height: tab.preferredHeight)
            let newFrameSize = win.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize)).size
            let dy = newFrameSize.height - frame.height
            frame.origin.y -= dy
            frame.size = newFrameSize
            win.setFrame(frame, display: true, animate: animate)
        }
    }

    // MARK: - 1. General Pane

    private func buildGeneralPane() -> NSView {
        let cfg = configStore.config
        let stack = makePaneStack()

        let isDefault = browserService.isDefaultBrowser()
        let defaultBtn = SettingsUI.button(title: isDefault ? "Vane is Default ✓" : "Set as Default…") { [weak self] in
            self?.browserService.requestSetAsDefaultBrowser { error in
                if let error {
                    SettingsUI.presentErrorSheet(
                        on: self?.window,
                        title: "Could not set Vane as default browser",
                        message: error.localizedDescription
                    )
                }
                self?.reloadCurrentTab()
            }
        }
        defaultBtn.isEnabled = !isDefault

        let launchCheck = SettingsUI.checkbox(isOn: cfg.launchAtLogin) { [weak self] on in
            self?.updateConfig { $0.launchAtLogin = on }
        }

        let showIconCheck = SettingsUI.checkbox(isOn: cfg.showMenuBarIcon) { [weak self] on in
            self?.updateConfig { $0.showMenuBarIcon = on }
        }

        let card1 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Default web browser",
                subtitle: "Vane intercepts links by acting as macOS's default browser.",
                trailing: defaultBtn
            ),
            SettingsUI.makeRow(title: "Launch at login", trailing: launchCheck)
        ])

        let card2 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Show menu bar icon",
                subtitle: "If hidden, launch Vane again to reveal it for 5 seconds.",
                trailing: showIconCheck
            )
        ])

        addFullWidth(card1, to: stack)
        addFullWidth(card2, to: stack)
        return SettingsUI.makeScrollable(stack)
    }

    // MARK: - 2. Browsers Pane

    private func buildBrowsersPane() -> NSView {
        let cfg = configStore.config
        let stack = makePaneStack()

        let primaryPopup = NSPopUpButton()
        primaryPopup.widthAnchor.constraint(equalToConstant: 200).isActive = true
        SettingsUI.populateDestinationPopUp(
            primaryPopup,
            browserService: browserService,
            selected: cfg.primaryDestination
        )
        SettingsUI.bind(primaryPopup) { [weak self, weak primaryPopup] in
            guard let destination = primaryPopup?.selectedItem?.representedObject as? Destination else { return }
            self?.updateConfig { $0.primaryDestination = destination }
        }

        let altPopup = NSPopUpButton()
        altPopup.widthAnchor.constraint(equalToConstant: 200).isActive = true
        SettingsUI.populateDestinationPopUp(
            altPopup,
            browserService: browserService,
            selected: cfg.alternativeDestination
        )
        SettingsUI.bind(altPopup) { [weak self, weak altPopup] in
            guard let destination = altPopup?.selectedItem?.representedObject as? Destination else { return }
            self?.updateConfig { $0.alternativeDestination = destination }
        }

        let chooseBtn = SettingsUI.button(title: "Choose…") { [weak self] in
            self?.openShownBrowsersSheet()
        }

        let exposedProfileCount = browserService.discoveredBrowsers.reduce(0) { sum, b in
            sum + ((b.supportsProfiles && b.profiles.count > 1) ? b.profiles.count : 0)
        }
        let browserCount = browserService.discoveredBrowsers.count
        let browserWord = browserCount == 1 ? "browser" : "browsers"
        let profileSummary: String
        if exposedProfileCount > 0 {
            profileSummary = "Detected \(browserCount) \(browserWord) and \(exposedProfileCount) profiles (Chromium & Firefox/Zen)."
        } else {
            profileSummary = "Detected \(browserCount) \(browserWord) (Chromium & Firefox/Zen multi-profile support)."
        }
        let rescanBtn = SettingsUI.button(title: "Rescan Browsers") { [weak self] in
            guard let self else { return }
            self.browserService.refresh(customAppPaths: self.configStore.config.customAppPaths)
            self.selectTab(.browsers, animate: false)
        }

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Primary browser", trailing: primaryPopup),
            SettingsUI.makeRow(
                title: "Alternative browser",
                subtitle: "Hold Fn while clicking a link to open it in the alternative browser.",
                trailing: altPopup
            ),
            SettingsUI.makeRow(
                title: "Shown browsers",
                subtitle: "Browsers, profiles, and custom shortcuts shown in the prompt and menu.",
                trailing: chooseBtn
            ),
            SettingsUI.makeRow(
                title: "Browser profiles",
                subtitle: profileSummary,
                trailing: rescanBtn
            )
        ])

        addFullWidth(card, to: stack)
        return SettingsUI.makeScrollable(stack)
    }

    // MARK: - 3. Apps Pane (Built-in Services)

    private func buildAppsPane() -> NSView {
        let cfg = configStore.config
        let stack = makePaneStack()

        let note = NSTextField(wrappingLabelWithString: "Open links for web services whose desktop app you have installed in that app or a chosen browser. For routing links clicked inside an app (like Slack), use a Rule with Source Apps.")
        note.font = NSFont.systemFont(ofSize: 11.5)
        note.textColor = .secondaryLabelColor
        addFullWidth(note, to: stack)

        var rows: [NSView] = []
        for def in BuiltInAppsRegistry.all {
            let appID = def.id
            let installedDesktopID = def.candidateBundleIDs.first { browserService.installedBundleIDs.contains($0) }
            guard installedDesktopID != nil || cfg.builtInAppOverrides[appID] != nil else { continue }
            let desktopApp: (name: String, bundleID: String)? = installedDesktopID.map { (def.name, $0) }
            let currentDest = cfg.builtInAppOverrides[appID]
            let defaultLabel = "Default (\(browserService.displayName(for: cfg.primaryDestination)))"

            let popup = NSPopUpButton()
            SettingsUI.populateDestinationPopUp(
                popup,
                browserService: browserService,
                selected: currentDest,
                defaultTitle: defaultLabel,
                desktopApp: desktopApp
            )
            popup.controlSize = .small
            popup.widthAnchor.constraint(equalToConstant: 210).isActive = true
            SettingsUI.bind(popup) { [weak self, weak popup] in
                if let destination = popup?.selectedItem?.representedObject as? Destination {
                    self?.updateConfig { $0.builtInAppOverrides[appID] = destination }
                } else {
                    self?.updateConfig { $0.builtInAppOverrides.removeValue(forKey: appID) }
                }
            }

            rows.append(SettingsUI.makeRow(title: def.name, trailing: popup))
        }

        let card = SettingsUI.makeCard(rows: rows)
        addFullWidth(card, to: stack)
        return SettingsUI.makeScrollable(stack)
    }

    // MARK: - 4. Prompt Pane

    private func buildPromptPane() -> NSView {
        let p = configStore.config.prompt
        let stack = makePaneStack()

        let namesCheck = SettingsUI.checkbox(isOn: p.showBrowserNames) { [weak self] on in
            self?.updateConfig { $0.prompt.showBrowserNames = on }
        }
        let urlCheck = SettingsUI.checkbox(isOn: p.showURL) { [weak self] on in
            self?.updateConfig { $0.prompt.showURL = on }
        }
        let badgeCheck = SettingsUI.checkbox(isOn: p.showProfileBadge) { [weak self] on in
            self?.updateConfig { $0.prompt.showProfileBadge = on }
        }
        let lockCheck = SettingsUI.checkbox(isOn: p.skipWhenScreenLocked) { [weak self] on in
            self?.updateConfig { $0.prompt.skipWhenScreenLocked = on }
        }

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Show browser names", trailing: namesCheck),
            SettingsUI.makeRow(title: "Show URL", trailing: urlCheck),
            SettingsUI.makeRow(
                title: "Show profile badge",
                subtitle: "Shows a badge with profile avatar or initials on profile icons.",
                trailing: badgeCheck
            ),
            SettingsUI.makeRow(
                title: "Skip prompt when screen is locked",
                subtitle: "Links will open in the alternative browser instead.",
                trailing: lockCheck
            )
        ])

        let previewBtn = SettingsUI.button(title: "Preview Prompt") { [weak self] in
            self?.onPreviewPrompt()
        }

        addFullWidth(card, to: stack)
        stack.addArrangedSubview(previewBtn)
        return SettingsUI.makeScrollable(stack)
    }

    // MARK: - 5. Rules Pane

    private func buildRulesPane() -> NSView {
        let root = NSView()

        let topBar = NSStackView()
        topBar.orientation = .horizontal
        topBar.translatesAutoresizingMaskIntoConstraints = false

        let hint = NSTextField(labelWithString: "Rules run top to bottom; first match wins.")
        hint.font = NSFont.systemFont(ofSize: 11.5)
        hint.textColor = .secondaryLabelColor

        let addBtn = SettingsUI.button(title: "+ Add Rule") { [weak self] in
            self?.openNewRuleSheet()
        }
        topBar.addArrangedSubview(hint)
        topBar.addArrangedSubview(NSView())
        topBar.addArrangedSubview(addBtn)

        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8
        listStack.translatesAutoresizingMaskIntoConstraints = false
        self.rulesTableStack = listStack

        let scroll = SettingsUI.makeScrollable(listStack, insets: NSEdgeInsets(top: 2, left: 2, bottom: 8, right: 2))
        scroll.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(topBar)
        root.addSubview(scroll)

        NSLayoutConstraint.activate([
            topBar.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            topBar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 18),
            topBar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),

            scroll.topAnchor.constraint(equalTo: topBar.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14)
        ])

        rebuildRulesList()
        return root
    }

    private func rebuildRulesList() {
        guard let listStack = rulesTableStack else { return }
        for sub in listStack.arrangedSubviews {
            listStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let rules = configStore.config.rules
        if rules.isEmpty {
            let empty = NSTextField(wrappingLabelWithString: "No rules yet.\nClick “+ Add Rule” to automatically route domains, regex patterns, or links from specific apps to a browser or profile.")
            empty.alignment = .center
            empty.font = NSFont.systemFont(ofSize: 12.5)
            empty.textColor = .secondaryLabelColor
            empty.translatesAutoresizingMaskIntoConstraints = false
            listStack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
            return
        }

        var rows: [NSView] = []
        for (idx, rule) in rules.enumerated() {
            let ruleID = rule.id

            let check = SettingsUI.checkbox(isOn: rule.enabled) { [weak self] on in
                self?.updateConfig { cfg in
                    if let i = cfg.rules.firstIndex(where: { $0.id == ruleID }) {
                        cfg.rules[i].enabled = on
                    }
                }
            }

            let destName = browserService.displayName(for: rule.destination)
            let summaryParts = rule.urlMatchers.map { "\($0.kind.rawValue):\($0.pattern)" } + rule.sourceApps.map { "from:\(browserService.displayName(for: .app(bundleID: $0)))" }
            let subtitle = "\(destName)  •  " + (summaryParts.isEmpty ? "All links" : summaryParts.joined(separator: ", "))

            let upBtn = SettingsUI.button(title: "↑", controlSize: .small) { [weak self] in
                self?.moveRule(id: ruleID, offset: -1)
            }
            upBtn.isEnabled = idx > 0

            let downBtn = SettingsUI.button(title: "↓", controlSize: .small) { [weak self] in
                self?.moveRule(id: ruleID, offset: 1)
            }
            downBtn.isEnabled = idx < rules.count - 1

            let editBtn = SettingsUI.button(title: "Edit", controlSize: .small) { [weak self] in
                self?.openEditRuleSheet(id: ruleID)
            }

            let delBtn = SettingsUI.button(title: "✕", controlSize: .small) { [weak self] in
                self?.updateConfig { cfg in
                    cfg.rules.removeAll { $0.id == ruleID }
                }
                self?.rebuildRulesList()
            }

            let trailing = NSStackView(views: [check, upBtn, downBtn, editBtn, delBtn])
            trailing.spacing = 4

            rows.append(SettingsUI.makeRow(
                title: rule.name.isEmpty ? "Unnamed Rule" : rule.name,
                subtitle: subtitle,
                maxSubtitleLines: 0,
                trailing: trailing
            ))
        }

        let card = SettingsUI.makeCard(rows: rows)
        listStack.addArrangedSubview(card)
        card.widthAnchor.constraint(equalTo: listStack.widthAnchor).isActive = true
    }

    // MARK: - 6. Advanced Pane

    private func buildAdvancedPane() -> NSView {
        let adv = configStore.config.advanced
        let stack = makePaneStack()

        let trackingCheck = SettingsUI.checkbox(isOn: adv.removeTrackingParameters) { [weak self] on in
            self?.updateConfig { $0.advanced.removeTrackingParameters = on }
        }
        let unwrapCheck = SettingsUI.checkbox(isOn: adv.unwrapRedirectsOffline) { [weak self] on in
            self?.updateConfig { $0.advanced.unwrapRedirectsOffline = on }
        }
        let expandOnlineCheck = SettingsUI.checkbox(isOn: adv.expandShortURLsOnline) { [weak self] on in
            self?.updateConfig { $0.advanced.expandShortURLsOnline = on }
        }
        let shortenersBtn = SettingsUI.button(title: "Custom Domains…", controlSize: .small) { [weak self] in
            self?.editShorteners()
        }
        let expandTrailing = NSStackView(views: [expandOnlineCheck, shortenersBtn])
        expandTrailing.spacing = 8

        let hkMenu = ShortcutRecorderButton(spec: adv.hotkeys.toggleMenu)
        hkMenu.onChange = { [weak self] spec in
            self?.updateConfig { $0.advanced.hotkeys.toggleMenu = spec }
        }
        let hkClipPrimary = ShortcutRecorderButton(spec: adv.hotkeys.openClipboardPrimary)
        hkClipPrimary.onChange = { [weak self] spec in
            self?.updateConfig { $0.advanced.hotkeys.openClipboardPrimary = spec }
        }
        let hkClipAlt = ShortcutRecorderButton(spec: adv.hotkeys.openClipboardAlternative)
        hkClipAlt.onChange = { [weak self] spec in
            self?.updateConfig { $0.advanced.hotkeys.openClipboardAlternative = spec }
        }

        let card1 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Remove tracking parameters",
                subtitle: "Strips 200+ UTM, click-ID, and site-specific tracking params offline.",
                trailing: trackingCheck
            ),
            SettingsUI.makeRow(
                title: "Unwrap redirect links offline",
                subtitle: "Strips Outlook SafeLinks, Google, Facebook, Slack, Reddit, and Proofpoint wrappers locally.",
                trailing: unwrapCheck
            ),
            SettingsUI.makeRow(
                title: "Expand short URLs online",
                subtitle: "Sends a HEAD request to resolve t.co, bit.ly, and custom shorteners before routing.",
                trailing: expandTrailing
            )
        ])

        let card2 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Toggle menu", trailing: hkMenu),
            SettingsUI.makeRow(title: "Open URL from clipboard with primary browser", trailing: hkClipPrimary),
            SettingsUI.makeRow(title: "Open URL from clipboard with alternative browser", trailing: hkClipAlt)
        ])

        stack.addArrangedSubview(SettingsUI.makeSectionHeader("URL Processing"))
        addFullWidth(card1, to: stack)
        stack.addArrangedSubview(SettingsUI.makeSectionHeader("Global Keyboard Shortcuts"))
        addFullWidth(card2, to: stack)
        if let failed = hotkeyManager?.failedRegistrations, !failed.isEmpty {
            let warn = NSTextField(wrappingLabelWithString: "One or more shortcuts could not be registered — another app or macOS shortcut is already using it.")
            warn.font = NSFont.systemFont(ofSize: 11, weight: .medium)
            warn.textColor = .systemOrange
            addFullWidth(warn, to: stack)
        }

        return SettingsUI.makeScrollable(stack)
    }

    // MARK: - Layout Helpers

    private func makePaneStack() -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func addFullWidth(_ view: NSView, to stack: NSStackView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    // MARK: - Sheet Actions

    private func openShownBrowsersSheet() {
        guard let win = window else { return }
        let sheet = ShownBrowsersSheetController(configStore: configStore, browserService: browserService)
        presentSheet(sheet, on: win)
    }

    private func openNewRuleSheet() {
        guard let win = window else { return }
        let newRule = RoutingRule(
            destination: configStore.config.primaryDestination,
            urlMatchers: [URLMatcher(kind: .domain, pattern: "")]
        )
        let sheet = RuleEditorSheetController(
            rule: newRule,
            browserService: browserService
        ) { [weak self] saved in
            self?.updateConfig { $0.rules.append(saved) }
        }
        presentSheet(sheet, on: win)
    }

    private func openEditRuleSheet(id: UUID) {
        guard let win = window,
              let existing = configStore.config.rules.first(where: { $0.id == id }) else { return }
        let sheet = RuleEditorSheetController(
            rule: existing,
            browserService: browserService
        ) { [weak self] updated in
            self?.updateConfig { cfg in
                if let i = cfg.rules.firstIndex(where: { $0.id == updated.id }) {
                    cfg.rules[i] = updated
                }
            }
        }
        presentSheet(sheet, on: win)
    }

    private func moveRule(id: UUID, offset: Int) {
        updateConfig { cfg in
            guard let i = cfg.rules.firstIndex(where: { $0.id == id }) else { return }
            let target = i + offset
            guard target >= 0 && target < cfg.rules.count else { return }
            cfg.rules.swapAt(i, target)
        }
        rebuildRulesList()
    }

    private func editShorteners() {
        guard let win = window else { return }
        let alert = NSAlert()
        alert.messageText = "Custom Shortener Domains"
        alert.informativeText = "Enter comma-separated domains (e.g. go.company.com, lnk.to) to expand in addition to the built-in shortener list."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        input.stringValue = configStore.config.advanced.customShortenerDomains.joined(separator: ", ")
        alert.accessoryView = input
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: win) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let domains = input.stringValue
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            self.updateConfig { $0.advanced.customShortenerDomains = domains }
        }
    }

    private func presentSheet(_ sheet: NSWindowController, on window: NSWindow) {
        guard let sheetWindow = sheet.window else { return }
        activeSheet = sheet
        window.beginSheet(sheetWindow) { [weak self] _ in
            self?.activeSheet = nil
            self?.reloadCurrentTab()
        }
    }
}
