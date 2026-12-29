import AppKit
import Foundation
import UniformTypeIdentifiers
import VaneCore

@MainActor
public final class SettingsWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate {
    public enum Tab: String, CaseIterable {
        case general
        case browsers
        case apps
        case prompt
        case rules
        case extras
        case advanced

        var title: String {
            switch self {
            case .general: return "General"
            case .browsers: return "Browsers"
            case .apps: return "Apps"
            case .prompt: return "Prompt"
            case .rules: return "Rules"
            case .extras: return "Extras"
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
            case .extras: return "sparkles"
            case .advanced: return "gearshape.2"
            }
        }

        var toolbarID: NSToolbarItem.Identifier {
            NSToolbarItem.Identifier("vane.settings.\(rawValue)")
        }

        var preferredHeight: CGFloat {
            switch self {
            case .general: return 360
            case .browsers: return 296
            case .apps: return 500
            case .prompt: return 360
            case .rules: return 460
            case .extras: return 360
            case .advanced: return 500
            }
        }
    }

    private let configStore: ConfigStore
    private let browserService: BrowserService
    private let ruleEngine: RuleEngine
    private let historyStore: HistoryStore
    private let hotkeyManager: GlobalHotkeyManager?
    private let onPreviewPrompt: () -> Void
    public var onClose: (() -> Void)?

    private var currentTab: Tab = .browsers
    private let containerView = NSView()
    private var activeSheet: NSWindowController?
    private var rulesTableStack: NSStackView?

    public init(
        configStore: ConfigStore,
        browserService: BrowserService,
        ruleEngine: RuleEngine,
        historyStore: HistoryStore,
        hotkeyManager: GlobalHotkeyManager? = nil,
        initialTab: Tab = .browsers,
        onPreviewPrompt: @escaping () -> Void
    ) {
        self.configStore = configStore
        self.browserService = browserService
        self.ruleEngine = ruleEngine
        self.historyStore = historyStore
        self.hotkeyManager = hotkeyManager
        self.onPreviewPrompt = onPreviewPrompt
        self.currentTab = initialTab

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

    public func refreshFromConfig() {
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
        case .extras: paneView = buildExtrasPane()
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
                self?.selectTab(.general, animate: false)
            }
        }
        defaultBtn.isEnabled = !isDefault

        let launchCheck = SettingsUI.checkbox(isOn: cfg.launchAtLogin) { [weak self] on in
            self?.configStore.update { $0.launchAtLogin = on }
        }

        let iconStyles = MenuBarIconStyle.allCases
        let iconPopup = SettingsUI.popup(
            titles: iconStyles.map(\.displayName),
            images: iconStyles.map { MenuBarController.makeMenuBarIcon(style: $0) },
            selectedIndex: iconStyles.firstIndex(of: cfg.menuBarIconStyle) ?? 0
        ) { [weak self] idx in
            guard idx >= 0 && idx < iconStyles.count else { return }
            self?.configStore.update { $0.menuBarIconStyle = iconStyles[idx] }
        }

        let showIconCheck = SettingsUI.checkbox(isOn: cfg.showMenuBarIcon) { [weak self] on in
            self?.configStore.update { $0.showMenuBarIcon = on }
        }

        let importBtn = SettingsUI.button(title: "Import…", controlSize: .small) { [weak self] in
            self?.importConfig()
        }
        let exportBtn = SettingsUI.button(title: "Export…", controlSize: .small) { [weak self] in
            self?.exportConfig()
        }
        let ioStack = NSStackView(views: [importBtn, exportBtn])
        ioStack.spacing = 6

        let card1 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Default web browser",
                subtitle: "Vane intercepts links by acting as macOS's default browser.",
                trailing: defaultBtn
            ),
            SettingsUI.makeRow(title: "Launch at login", trailing: launchCheck)
        ])

        let card2 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Menu bar icon", trailing: iconPopup),
            SettingsUI.makeRow(
                title: "Show menu bar icon",
                subtitle: "If hidden, launch Vane again to reveal it for 5 seconds.",
                trailing: showIconCheck
            ),
            SettingsUI.makeRow(
                title: "Configuration",
                subtitle: configStore.configURL.path,
                trailing: ioStack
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
            selected: cfg.primaryDestination,
            includePrompt: true
        )
        SettingsUI.bind(primaryPopup) { [weak self, weak primaryPopup] in
            guard let box = primaryPopup?.selectedItem?.representedObject as? DestinationBox else { return }
            self?.configStore.update { $0.primaryDestination = box.destination }
        }

        let altPopup = NSPopUpButton()
        altPopup.widthAnchor.constraint(equalToConstant: 200).isActive = true
        SettingsUI.populateDestinationPopUp(
            altPopup,
            browserService: browserService,
            selected: cfg.alternativeDestination,
            includePrompt: true
        )
        SettingsUI.bind(altPopup) { [weak self, weak altPopup] in
            guard let box = altPopup?.selectedItem?.representedObject as? DestinationBox else { return }
            self?.configStore.update { $0.alternativeDestination = box.destination }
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
            self.browserService.clearIconCache()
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

        let note = NSTextField(wrappingLabelWithString: "Open links for specific web services directly in their native desktop app or a chosen browser. For routing links clicked inside an app (like Slack), use a Rule with Source Apps.")
        note.font = NSFont.systemFont(ofSize: 11.5)
        note.textColor = .secondaryLabelColor
        addFullWidth(note, to: stack)

        var rows: [NSView] = []
        for def in BuiltInAppsRegistry.all {
            let appID = def.id
            let installedDesktopID = def.candidateBundleIDs.first { browserService.installedBundleIDs.contains($0) }
            let extra: (name: String, bundleID: String)? = installedDesktopID.map { (def.name, $0) }
            let currentDest = cfg.builtInAppOverrides[appID]
            let defaultLabel = "Default (\(browserService.displayName(for: cfg.primaryDestination)))"

            let popup = LazyDestinationPopUpButton(
                browserService: browserService,
                selected: currentDest,
                includePrompt: true,
                includeCopyURL: false,
                includeDefaultPlaceholder: defaultLabel,
                extraAppDestination: extra
            )
            popup.controlSize = .small
            popup.widthAnchor.constraint(equalToConstant: 210).isActive = true
            SettingsUI.bind(popup) { [weak self, weak popup] in
                if let box = popup?.selectedItem?.representedObject as? DestinationBox {
                    self?.configStore.update { $0.builtInAppOverrides[appID] = box.destination }
                } else {
                    self?.configStore.update { $0.builtInAppOverrides.removeValue(forKey: appID) }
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

        let sizes = PromptIconSize.allCases
        let sizeSeg = SettingsUI.segmented(
            labels: sizes.map(\.displayName),
            selectedIndex: sizes.firstIndex(of: p.iconSize) ?? 1
        ) { [weak self] idx in
            guard idx >= 0 && idx < sizes.count else { return }
            self?.configStore.update { $0.prompt.iconSize = sizes[idx] }
        }

        let namesCheck = SettingsUI.checkbox(isOn: p.showBrowserNames) { [weak self] on in
            self?.configStore.update { $0.prompt.showBrowserNames = on }
        }
        let urlCheck = SettingsUI.checkbox(isOn: p.showURL) { [weak self] on in
            self?.configStore.update { $0.prompt.showURL = on }
        }
        let badgeCheck = SettingsUI.checkbox(isOn: p.showProfileBadge) { [weak self] on in
            self?.configStore.update { $0.prompt.showProfileBadge = on }
        }
        let lockCheck = SettingsUI.checkbox(isOn: p.skipWhenScreenLocked) { [weak self] on in
            self?.configStore.update { $0.prompt.skipWhenScreenLocked = on }
        }

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Icon size", trailing: sizeSeg),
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
                self?.configStore.update { cfg in
                    if let i = cfg.rules.firstIndex(where: { $0.id == ruleID }) {
                        cfg.rules[i].enabled = on
                    }
                }
            }

            let destName = browserService.displayName(for: rule.destination)
            let summaryParts = rule.urlMatchers.map { "\($0.kind.rawValue):\($0.pattern)" } + rule.sourceApps.map { "from:\($0)" }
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
                self?.configStore.update { cfg in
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

    // MARK: - 6. Extras Pane

    private func buildExtrasPane() -> NSView {
        let ex = configStore.config.extras
        let stack = makePaneStack()

        let stripOpen = SettingsUI.checkbox(isOn: ex.removeTrackingOnOpen) { [weak self] on in
            self?.configStore.update { $0.extras.removeTrackingOnOpen = on }
        }
        let stripCopy = SettingsUI.checkbox(isOn: ex.removeTrackingOnCopy) { [weak self] on in
            self?.configStore.update { $0.extras.removeTrackingOnCopy = on }
        }
        let mailto = SettingsUI.checkbox(isOn: ex.stripMailtoOnCopy) { [weak self] on in
            self?.configStore.update { $0.extras.stripMailtoOnCopy = on }
        }
        let https = SettingsUI.checkbox(isOn: ex.forceHTTPS) { [weak self] on in
            self?.configStore.update { $0.extras.forceHTTPS = on }
        }
        let songlink = SettingsUI.checkbox(isOn: ex.convertMusicToSonglink) { [weak self] on in
            self?.configStore.update { $0.extras.convertMusicToSonglink = on }
        }

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Remove tracking parameters when opening links",
                subtitle: "Strips 200+ UTM, click-ID, and site-specific tracking params offline.",
                trailing: stripOpen
            ),
            SettingsUI.makeRow(
                title: "Remove tracking parameters when copying links",
                trailing: stripCopy
            ),
            SettingsUI.makeRow(
                title: "Remove leading “mailto:” when copying email addresses",
                trailing: mailto
            ),
            SettingsUI.makeRow(
                title: "Force opened links to be HTTPS",
                subtitle: "Upgrades unmatched http:// links (excludes localhost & local network addresses).",
                trailing: https
            ),
            SettingsUI.makeRow(
                title: "Convert copied music links to Songlink",
                subtitle: "Supports Apple Music, Spotify, TIDAL, and Deezer.",
                trailing: songlink
            )
        ])

        addFullWidth(card, to: stack)
        return SettingsUI.makeScrollable(stack)
    }

    // MARK: - 7. Advanced Pane

    private func buildAdvancedPane() -> NSView {
        let adv = configStore.config.advanced
        let stack = makePaneStack()

        let unwrapCheck = SettingsUI.checkbox(isOn: adv.unwrapRedirectsOffline) { [weak self] on in
            self?.configStore.update { $0.advanced.unwrapRedirectsOffline = on }
        }
        let expandOnlineCheck = SettingsUI.checkbox(isOn: adv.expandShortURLsOnline) { [weak self] on in
            self?.configStore.update { $0.advanced.expandShortURLsOnline = on }
        }
        let shortenersBtn = SettingsUI.button(title: "Custom Domains…", controlSize: .small) { [weak self] in
            self?.editShorteners()
        }
        let expandTrailing = NSStackView(views: [expandOnlineCheck, shortenersBtn])
        expandTrailing.spacing = 8

        let globalJSCheck = SettingsUI.checkbox(isOn: adv.globalTransformEnabled) { [weak self] on in
            self?.configStore.update { $0.advanced.globalTransformEnabled = on }
        }
        let globalJSBtn = SettingsUI.button(title: "Edit Script…", controlSize: .small) { [weak self] in
            self?.editGlobalScript()
        }
        let globalJSTrailing = NSStackView(views: [globalJSCheck, globalJSBtn])
        globalJSTrailing.spacing = 8

        let hkMenu = ShortcutRecorderButton(spec: adv.hotkeys.toggleMenu)
        hkMenu.onChange = { [weak self] spec in
            self?.configStore.update { $0.advanced.hotkeys.toggleMenu = spec }
        }
        let hkClipPrimary = ShortcutRecorderButton(spec: adv.hotkeys.openClipboardPrimary)
        hkClipPrimary.onChange = { [weak self] spec in
            self?.configStore.update { $0.advanced.hotkeys.openClipboardPrimary = spec }
        }
        let hkClipAlt = ShortcutRecorderButton(spec: adv.hotkeys.openClipboardAlternative)
        hkClipAlt.onChange = { [weak self] spec in
            self?.configStore.update { $0.advanced.hotkeys.openClipboardAlternative = spec }
        }

        let histCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        histCheck.state = adv.storeHistory ? .on : .off
        SettingsUI.bind(histCheck) { [weak self, weak histCheck] in
            guard let self, let histCheck else { return }
            let turningOn = (histCheck.state == .on)
            if turningOn {
                self.configStore.update { $0.advanced.storeHistory = true }
                return
            }
            let existingCount = self.historyStore.historyEntries().count
            guard existingCount > 0, let win = self.window else {
                self.configStore.update { $0.advanced.storeHistory = false }
                self.historyStore.clearHistory()
                return
            }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Clear saved link history?"
            alert.informativeText = "Disabling history will permanently remove \(existingCount) saved \(existingCount == 1 ? "entry" : "entries")."
            alert.addButton(withTitle: "Disable & Clear")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: win) { [weak self, weak histCheck] response in
                guard let self else { return }
                if response == .alertFirstButtonReturn {
                    self.configStore.update { $0.advanced.storeHistory = false }
                    self.historyStore.clearHistory()
                } else {
                    histCheck?.state = .on
                }
            }
        }

        let card1 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Unwrap redirect links offline",
                subtitle: "Strips Outlook SafeLinks, Google, Facebook, Slack, Reddit, and Proofpoint wrappers locally.",
                trailing: unwrapCheck
            ),
            SettingsUI.makeRow(
                title: "Expand short URLs online",
                subtitle: "Sends a HEAD request to resolve t.co, bit.ly, and custom shorteners before routing.",
                trailing: expandTrailing
            ),
            SettingsUI.makeRow(
                title: "Transform all URLs before matching rules",
                subtitle: "Runs lazy JavaScriptCore after expansion & tracking removal, before rules evaluate.",
                trailing: globalJSTrailing
            )
        ])

        let card2 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Toggle menu", trailing: hkMenu),
            SettingsUI.makeRow(title: "Open URL from clipboard with primary browser", trailing: hkClipPrimary),
            SettingsUI.makeRow(title: "Open URL from clipboard with alternative browser", trailing: hkClipAlt)
        ])

        let card3 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Store history of the last 100 opened links", trailing: histCheck)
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
        stack.addArrangedSubview(SettingsUI.makeSectionHeader("History"))
        addFullWidth(card3, to: stack)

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

    private func exportConfig() {
        guard let win = window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "vane-config.json"
        panel.allowedContentTypes = [.json]
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            do {
                let data = try self.configStore.exportJSON()
                try data.write(to: url, options: .atomic)
            } catch {
                SettingsUI.presentErrorSheet(
                    on: self.window,
                    title: "Could not export configuration",
                    message: error.localizedDescription
                )
            }
        }
    }

    private func importConfig() {
        guard let win = window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            do {
                let data = try Data(contentsOf: url)
                try self.configStore.importJSON(data)
                self.selectTab(self.currentTab, animate: false)
            } catch {
                SettingsUI.presentErrorSheet(
                    on: self.window,
                    title: "Could not import configuration",
                    message: error.localizedDescription
                )
            }
        }
    }

    private func openShownBrowsersSheet() {
        guard let win = window else { return }
        let sheet = ShownBrowsersSheetController(configStore: configStore, browserService: browserService) { [weak self] in
            self?.selectTab(.browsers, animate: false)
        }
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
            browserService: browserService,
            ruleEngine: ruleEngine
        ) { [weak self] saved in
            self?.configStore.update { $0.rules.append(saved) }
            self?.rebuildRulesList()
        }
        presentSheet(sheet, on: win)
    }

    private func openEditRuleSheet(id: UUID) {
        guard let win = window,
              let existing = configStore.config.rules.first(where: { $0.id == id }) else { return }
        let sheet = RuleEditorSheetController(
            rule: existing,
            browserService: browserService,
            ruleEngine: ruleEngine
        ) { [weak self] updated in
            self?.configStore.update { cfg in
                if let i = cfg.rules.firstIndex(where: { $0.id == updated.id }) {
                    cfg.rules[i] = updated
                }
            }
            self?.rebuildRulesList()
        }
        presentSheet(sheet, on: win)
    }

    private func moveRule(id: UUID, offset: Int) {
        configStore.update { cfg in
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
            self.configStore.update { $0.advanced.customShortenerDomains = domains }
        }
    }

    private func editGlobalScript() {
        guard let win = window else { return }
        let sheet = ScriptEditorSheetController(
            title: "Global Pre-Rule URL Transform",
            initialScript: configStore.config.advanced.globalTransformScript,
            sampleURL: "https://example.com/redirect?target=https://github.com",
            ruleEngine: ruleEngine
        ) { [weak self] newScript in
            self?.configStore.update { $0.advanced.globalTransformScript = newScript }
        }
        presentSheet(sheet, on: win)
    }

    private func presentSheet(_ sheet: NSWindowController, on window: NSWindow) {
        guard let sheetWindow = sheet.window else { return }
        activeSheet = sheet
        window.beginSheet(sheetWindow) { [weak self] _ in
            self?.activeSheet = nil
        }
    }
}
