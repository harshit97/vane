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
            case .browsers: return 340
            case .apps: return 500
            case .prompt: return 360
            case .rules: return 460
            case .extras: return 360
            case .advanced: return 490
            }
        }
    }

    private let configStore: ConfigStore
    private let browserService: BrowserService
    private let ruleEngine: RuleEngine
    private let historyStore: HistoryStore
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
        onPreviewPrompt: @escaping () -> Void
    ) {
        self.configStore = configStore
        self.browserService = browserService
        self.ruleEngine = ruleEngine
        self.historyStore = historyStore
        self.onPreviewPrompt = onPreviewPrompt

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 340),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.toolbarStyle = .preference
        window.title = Tab.browsers.title
        window.isReleasedWhenClosed = false
        window.center()

        super.init(window: window)
        window.delegate = self

        let toolbar = NSToolbar(identifier: "VaneSettingsToolbar")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        toolbar.selectedItemIdentifier = Tab.browsers.toolbarID
        window.toolbar = toolbar

        containerView.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = containerView
        selectTab(.browsers, animate: false)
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
        let defaultBtn = NSButton(
            title: isDefault ? "Vane is Default ✓" : "Set as Default…",
            target: self,
            action: #selector(setDefaultBrowserClicked(_:))
        )
        defaultBtn.bezelStyle = .rounded
        defaultBtn.isEnabled = !isDefault

        let launchCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleLaunchAtLogin(_:)))
        launchCheck.state = cfg.launchAtLogin ? .on : .off

        let iconPopup = NSPopUpButton()
        for style in MenuBarIconStyle.allCases {
            iconPopup.addItem(withTitle: style.displayName)
            iconPopup.lastItem?.image = NSImage(systemSymbolName: style.sfSymbolName, accessibilityDescription: nil)
        }
        if let idx = MenuBarIconStyle.allCases.firstIndex(of: cfg.menuBarIconStyle) {
            iconPopup.selectItem(at: idx)
        }
        iconPopup.target = self
        iconPopup.action = #selector(menuBarStyleChanged(_:))

        let showIconCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleShowMenuBarIcon(_:)))
        showIconCheck.state = cfg.showMenuBarIcon ? .on : .off

        let exportBtn = NSButton(title: "Export…", target: self, action: #selector(exportConfigClicked))
        exportBtn.bezelStyle = .rounded
        exportBtn.controlSize = .small
        let importBtn = NSButton(title: "Import…", target: self, action: #selector(importConfigClicked))
        importBtn.bezelStyle = .rounded
        importBtn.controlSize = .small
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
        return wrapScrollable(stack)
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
        primaryPopup.target = self
        primaryPopup.action = #selector(primaryBrowserChanged(_:))

        let altPopup = NSPopUpButton()
        altPopup.widthAnchor.constraint(equalToConstant: 200).isActive = true
        SettingsUI.populateDestinationPopUp(
            altPopup,
            browserService: browserService,
            selected: cfg.alternativeDestination,
            includePrompt: true
        )
        altPopup.target = self
        altPopup.action = #selector(alternativeBrowserChanged(_:))

        let chooseBtn = NSButton(title: "Choose…", target: self, action: #selector(openShownBrowsersSheet))
        chooseBtn.bezelStyle = .rounded

        let profileCount = browserService.discoveredBrowsers.reduce(0) { $0 + $1.profiles.count }
        let profileWord = profileCount == 1 ? "profile" : "profiles"
        let browserWord = browserService.discoveredBrowsers.count == 1 ? "browser" : "browsers"
        let rescanBtn = NSButton(title: "Rescan Browsers", target: self, action: #selector(rescanBrowsersClicked))
        rescanBtn.bezelStyle = .rounded

        let card = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Browser", trailing: primaryPopup),
            SettingsUI.makeRow(
                title: "Alternative browser",
                subtitle: "Press the Fn key while clicking a link to open it in the alternative browser.",
                helpTooltip: "Hold Fn while clicking any link to bypass rules and use this browser or prompt.",
                trailing: altPopup
            ),
            SettingsUI.makeRow(
                title: "Shown browsers",
                subtitle: "Browsers, profiles, and custom shortcuts shown in the prompt and menu.",
                trailing: chooseBtn
            ),
            SettingsUI.makeRow(
                title: "Browser profiles",
                subtitle: "Detected \(browserService.discoveredBrowsers.count) \(browserWord) and \(profileCount) \(profileWord) (Chromium & Firefox/Zen).",
                trailing: rescanBtn
            )
        ])

        addFullWidth(card, to: stack)
        return wrapScrollable(stack)
    }

    // MARK: - 3. Apps Pane (29 Built-in Services)

    private func buildAppsPane() -> NSView {
        let cfg = configStore.config
        let stack = makePaneStack()

        let note = NSTextField(wrappingLabelWithString: "Open links for specific web services directly in their native desktop app or a chosen browser. For routing links clicked inside an app (like Slack), use a Rule with Source Apps.")
        note.font = NSFont.systemFont(ofSize: 11.5)
        note.textColor = .secondaryLabelColor
        addFullWidth(note, to: stack)

        var rows: [NSView] = []
        for (idx, def) in BuiltInAppsRegistry.all.enumerated() {
            let popup = NSPopUpButton()
            popup.controlSize = .small
            popup.widthAnchor.constraint(equalToConstant: 210).isActive = true
            popup.tag = idx
            popup.target = self
            popup.action = #selector(builtInAppChanged(_:))

            let installedDesktopID = def.candidateBundleIDs.first { browserService.installedBundleIDs.contains($0) }
            let extra: (name: String, bundleID: String)? = installedDesktopID.map { (def.name, $0) }
            let currentDest = cfg.builtInAppOverrides[def.id]
            let defaultLabel = "Default (\(browserService.displayName(for: cfg.primaryDestination)))"

            SettingsUI.populateDestinationPopUp(
                popup,
                browserService: browserService,
                selected: currentDest ?? .prompt,
                includePrompt: true,
                includeCopyURL: false,
                includeDefaultPlaceholder: defaultLabel,
                extraAppDestination: extra
            )
            if currentDest == nil {
                popup.selectItem(at: 0)
            }

            rows.append(SettingsUI.makeRow(title: def.name, trailing: popup))
        }

        let card = SettingsUI.makeCard(rows: rows)
        addFullWidth(card, to: stack)
        return wrapScrollable(stack)
    }

    // MARK: - 4. Prompt Pane

    private func buildPromptPane() -> NSView {
        let p = configStore.config.prompt
        let stack = makePaneStack()

        let sizeSeg = NSSegmentedControl(
            labels: PromptIconSize.allCases.map(\.displayName),
            trackingMode: .selectOne,
            target: self,
            action: #selector(promptIconSizeChanged(_:))
        )
        sizeSeg.selectedSegment = PromptIconSize.allCases.firstIndex(of: p.iconSize) ?? 1

        let namesCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(togglePromptNames(_:)))
        namesCheck.state = p.showBrowserNames ? .on : .off

        let urlCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(togglePromptURL(_:)))
        urlCheck.state = p.showURL ? .on : .off

        let badgeCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(togglePromptBadge(_:)))
        badgeCheck.state = p.showProfileBadge ? .on : .off

        let lockCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleSkipLocked(_:)))
        lockCheck.state = p.skipWhenScreenLocked ? .on : .off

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

        let previewBtn = NSButton(title: "Preview Prompt", target: self, action: #selector(previewPromptClicked))
        previewBtn.bezelStyle = .rounded

        addFullWidth(card, to: stack)
        stack.addArrangedSubview(previewBtn)
        return wrapScrollable(stack)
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

        let addBtn = NSButton(title: "+ Add Rule", target: self, action: #selector(addRuleClicked))
        addBtn.bezelStyle = .rounded
        topBar.addArrangedSubview(hint)
        topBar.addArrangedSubview(NSView())
        topBar.addArrangedSubview(addBtn)

        let listStack = NSStackView()
        listStack.orientation = .vertical
        listStack.alignment = .leading
        listStack.spacing = 8
        listStack.translatesAutoresizingMaskIntoConstraints = false
        self.rulesTableStack = listStack

        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(listStack)

        let scroll = NSScrollView()
        scroll.documentView = doc
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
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
            scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            listStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 2),
            listStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
            listStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 2),
            listStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -2)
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
            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleRuleEnabled(_:)))
            check.state = rule.enabled ? .on : .off
            check.tag = idx

            let destName = browserService.displayName(for: rule.destination)
            let summaryParts = rule.urlMatchers.map { "\($0.kind.rawValue):\($0.pattern)" } + rule.sourceApps.map { "from:\($0)" }
            let subtitle = "\(destName)  •  " + (summaryParts.isEmpty ? "All links" : summaryParts.joined(separator: ", "))

            let upBtn = NSButton(title: "↑", target: self, action: #selector(moveRuleUp(_:)))
            upBtn.bezelStyle = .rounded
            upBtn.controlSize = .small
            upBtn.tag = idx
            upBtn.isEnabled = idx > 0

            let downBtn = NSButton(title: "↓", target: self, action: #selector(moveRuleDown(_:)))
            downBtn.bezelStyle = .rounded
            downBtn.controlSize = .small
            downBtn.tag = idx
            downBtn.isEnabled = idx < rules.count - 1

            let editBtn = NSButton(title: "Edit", target: self, action: #selector(editRuleClicked(_:)))
            editBtn.bezelStyle = .rounded
            editBtn.controlSize = .small
            editBtn.tag = idx

            let delBtn = NSButton(title: "✕", target: self, action: #selector(deleteRuleClicked(_:)))
            delBtn.bezelStyle = .rounded
            delBtn.controlSize = .small
            delBtn.tag = idx

            let trailing = NSStackView(views: [check, upBtn, downBtn, editBtn, delBtn])
            trailing.spacing = 4

            rows.append(SettingsUI.makeRow(
                title: rule.name.isEmpty ? "Unnamed Rule" : rule.name,
                subtitle: subtitle,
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

        let stripOpen = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleStripOpen(_:)))
        stripOpen.state = ex.removeTrackingOnOpen ? .on : .off

        let stripCopy = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleStripCopy(_:)))
        stripCopy.state = ex.removeTrackingOnCopy ? .on : .off

        let mailto = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleStripMailto(_:)))
        mailto.state = ex.stripMailtoOnCopy ? .on : .off

        let https = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleForceHTTPS(_:)))
        https.state = ex.forceHTTPS ? .on : .off

        let songlink = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleSonglink(_:)))
        songlink.state = ex.convertMusicToSonglink ? .on : .off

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
        return wrapScrollable(stack)
    }

    // MARK: - 7. Advanced Pane

    private func buildAdvancedPane() -> NSView {
        let adv = configStore.config.advanced
        let stack = makePaneStack()

        let expandCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleExpandURLs(_:)))
        expandCheck.state = adv.expandRedirectsAndShortURLs ? .on : .off
        let shortenersBtn = NSButton(title: "Custom Domains…", target: self, action: #selector(editShortenersClicked))
        shortenersBtn.bezelStyle = .rounded
        shortenersBtn.controlSize = .small
        let expandTrailing = NSStackView(views: [expandCheck, shortenersBtn])
        expandTrailing.spacing = 8

        let globalJSCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleGlobalTransform(_:)))
        globalJSCheck.state = adv.globalTransformEnabled ? .on : .off
        let globalJSBtn = NSButton(title: "Edit Script…", target: self, action: #selector(editGlobalScriptClicked))
        globalJSBtn.bezelStyle = .rounded
        globalJSBtn.controlSize = .small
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

        let histCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleStoreHistory(_:)))
        histCheck.state = adv.storeHistory ? .on : .off

        let extPromptCheck = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleForcePromptExt(_:)))
        extPromptCheck.state = adv.forcePromptFromExtension ? .on : .off

        let card1 = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(
                title: "Expand redirect and short URLs",
                subtitle: "Unwraps SafeLinks/Google/Slack/Facebook redirects offline and resolves shorteners.",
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
            SettingsUI.makeRow(title: "Store history of the last 100 opened links", trailing: histCheck),
            SettingsUI.makeRow(
                title: "Force show prompt when opening from browser extension",
                subtitle: "Hold Option when activating to bypass the prompt.",
                trailing: extPromptCheck
            )
        ])

        stack.addArrangedSubview(SettingsUI.makeSectionHeader("URL Processing"))
        addFullWidth(card1, to: stack)
        stack.addArrangedSubview(SettingsUI.makeSectionHeader("Global Keyboard Shortcuts"))
        addFullWidth(card2, to: stack)
        stack.addArrangedSubview(SettingsUI.makeSectionHeader("History & Extensions"))
        addFullWidth(card3, to: stack)

        return wrapScrollable(stack)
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

    private func wrapScrollable(_ stack: NSStackView) -> NSView {
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        let scroll = NSScrollView()
        scroll.documentView = doc
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -18)
        ])
        return scroll
    }

    // MARK: - Actions

    @objc private func setDefaultBrowserClicked(_ sender: NSButton) {
        browserService.requestSetAsDefaultBrowser { [weak self] _ in
            self?.selectTab(.general, animate: false)
        }
    }

    @objc private func toggleLaunchAtLogin(_ sender: NSButton) {
        configStore.update { $0.launchAtLogin = (sender.state == .on) }
    }

    @objc private func menuBarStyleChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        guard idx >= 0 && idx < MenuBarIconStyle.allCases.count else { return }
        configStore.update { $0.menuBarIconStyle = MenuBarIconStyle.allCases[idx] }
    }

    @objc private func toggleShowMenuBarIcon(_ sender: NSButton) {
        configStore.update { $0.showMenuBarIcon = (sender.state == .on) }
    }

    @objc private func exportConfigClicked() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "vane-config.json"
        panel.allowedContentTypes = [.json]
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            if let data = try? self.configStore.exportJSON() {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    @objc private func importConfigClicked() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self,
                  let data = try? Data(contentsOf: url) else { return }
            try? self.configStore.importJSON(data)
            self.selectTab(self.currentTab, animate: false)
        }
    }

    @objc private func primaryBrowserChanged(_ sender: NSPopUpButton) {
        if let box = sender.selectedItem?.representedObject as? DestinationBox {
            configStore.update { $0.primaryDestination = box.destination }
        }
    }

    @objc private func alternativeBrowserChanged(_ sender: NSPopUpButton) {
        if let box = sender.selectedItem?.representedObject as? DestinationBox {
            configStore.update { $0.alternativeDestination = box.destination }
        }
    }

    @objc private func openShownBrowsersSheet() {
        guard let win = window else { return }
        let sheet = ShownBrowsersSheetController(configStore: configStore, browserService: browserService) { [weak self] in
            self?.selectTab(.browsers, animate: false)
        }
        activeSheet = sheet
        win.beginSheet(sheet.window!) { [weak self] _ in
            self?.activeSheet = nil
        }
    }

    @objc private func rescanBrowsersClicked() {
        browserService.clearIconCache()
        browserService.refresh(customAppPaths: configStore.config.customAppPaths)
        selectTab(.browsers, animate: false)
    }

    @objc private func builtInAppChanged(_ sender: NSPopUpButton) {
        let idx = sender.tag
        guard idx >= 0 && idx < BuiltInAppsRegistry.all.count else { return }
        let appID = BuiltInAppsRegistry.all[idx].id
        if let box = sender.selectedItem?.representedObject as? DestinationBox {
            configStore.update { $0.builtInAppOverrides[appID] = box.destination }
        } else {
            configStore.update { $0.builtInAppOverrides.removeValue(forKey: appID) }
        }
    }

    @objc private func promptIconSizeChanged(_ sender: NSSegmentedControl) {
        let idx = sender.selectedSegment
        guard idx >= 0 && idx < PromptIconSize.allCases.count else { return }
        configStore.update { $0.prompt.iconSize = PromptIconSize.allCases[idx] }
    }

    @objc private func togglePromptNames(_ sender: NSButton) {
        configStore.update { $0.prompt.showBrowserNames = (sender.state == .on) }
    }

    @objc private func togglePromptURL(_ sender: NSButton) {
        configStore.update { $0.prompt.showURL = (sender.state == .on) }
    }

    @objc private func togglePromptBadge(_ sender: NSButton) {
        configStore.update { $0.prompt.showProfileBadge = (sender.state == .on) }
    }

    @objc private func toggleSkipLocked(_ sender: NSButton) {
        configStore.update { $0.prompt.skipWhenScreenLocked = (sender.state == .on) }
    }

    @objc private func previewPromptClicked() {
        onPreviewPrompt()
    }

    @objc private func addRuleClicked() {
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
        activeSheet = sheet
        win.beginSheet(sheet.window!) { [weak self] _ in
            self?.activeSheet = nil
        }
    }

    @objc private func editRuleClicked(_ sender: NSButton) {
        let idx = sender.tag
        guard let win = window, idx >= 0 && idx < configStore.config.rules.count else { return }
        let existing = configStore.config.rules[idx]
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
        activeSheet = sheet
        win.beginSheet(sheet.window!) { [weak self] _ in
            self?.activeSheet = nil
        }
    }

    @objc private func toggleRuleEnabled(_ sender: NSButton) {
        let idx = sender.tag
        configStore.update { cfg in
            if idx >= 0 && idx < cfg.rules.count {
                cfg.rules[idx].enabled = (sender.state == .on)
            }
        }
    }

    @objc private func moveRuleUp(_ sender: NSButton) {
        let idx = sender.tag
        configStore.update { cfg in
            if idx > 0 && idx < cfg.rules.count {
                cfg.rules.swapAt(idx, idx - 1)
            }
        }
        rebuildRulesList()
    }

    @objc private func moveRuleDown(_ sender: NSButton) {
        let idx = sender.tag
        configStore.update { cfg in
            if idx >= 0 && idx + 1 < cfg.rules.count {
                cfg.rules.swapAt(idx, idx + 1)
            }
        }
        rebuildRulesList()
    }

    @objc private func deleteRuleClicked(_ sender: NSButton) {
        let idx = sender.tag
        configStore.update { cfg in
            if idx >= 0 && idx < cfg.rules.count {
                cfg.rules.remove(at: idx)
            }
        }
        rebuildRulesList()
    }

    @objc private func toggleStripOpen(_ sender: NSButton) {
        configStore.update { $0.extras.removeTrackingOnOpen = (sender.state == .on) }
    }

    @objc private func toggleStripCopy(_ sender: NSButton) {
        configStore.update { $0.extras.removeTrackingOnCopy = (sender.state == .on) }
    }

    @objc private func toggleStripMailto(_ sender: NSButton) {
        configStore.update { $0.extras.stripMailtoOnCopy = (sender.state == .on) }
    }

    @objc private func toggleForceHTTPS(_ sender: NSButton) {
        configStore.update { $0.extras.forceHTTPS = (sender.state == .on) }
    }

    @objc private func toggleSonglink(_ sender: NSButton) {
        configStore.update { $0.extras.convertMusicToSonglink = (sender.state == .on) }
    }

    @objc private func toggleExpandURLs(_ sender: NSButton) {
        configStore.update { $0.advanced.expandRedirectsAndShortURLs = (sender.state == .on) }
    }

    @objc private func editShortenersClicked() {
        let alert = NSAlert()
        alert.messageText = "Custom Shortener Domains"
        alert.informativeText = "Enter comma-separated domains (e.g. go.company.com, lnk.to) to expand in addition to the built-in shortener list."
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        input.stringValue = configStore.config.advanced.customShortenerDomains.joined(separator: ", ")
        alert.accessoryView = input
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            let domains = input.stringValue
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
            configStore.update { $0.advanced.customShortenerDomains = domains }
        }
    }

    @objc private func toggleGlobalTransform(_ sender: NSButton) {
        configStore.update { $0.advanced.globalTransformEnabled = (sender.state == .on) }
    }

    @objc private func editGlobalScriptClicked() {
        guard let win = window else { return }
        let sheet = ScriptEditorSheetController(
            title: "Global Pre-Rule URL Transform",
            initialScript: configStore.config.advanced.globalTransformScript,
            sampleURL: "https://example.com/redirect?target=https://github.com",
            ruleEngine: ruleEngine
        ) { [weak self] newScript in
            self?.configStore.update { $0.advanced.globalTransformScript = newScript }
        }
        activeSheet = sheet
        win.beginSheet(sheet.window!) { [weak self] _ in
            self?.activeSheet = nil
        }
    }

    @objc private func toggleStoreHistory(_ sender: NSButton) {
        let on = (sender.state == .on)
        configStore.update { $0.advanced.storeHistory = on }
        if !on {
            historyStore.clearHistory()
        }
    }

    @objc private func toggleForcePromptExt(_ sender: NSButton) {
        configStore.update { $0.advanced.forcePromptFromExtension = (sender.state == .on) }
    }
}
