import AppKit
import Foundation
import UniformTypeIdentifiers
import VaneCore

@MainActor
final class RuleEditorSheetController: NSWindowController, NSTextFieldDelegate {
    private let browserService: BrowserService
    private let ruleEngine: RuleEngine
    private var rule: RoutingRule
    private let onSave: (RoutingRule) -> Void

    private let nameField = NSTextField()
    private let destPopup = NSPopUpButton()
    private let sampleURLField = NSTextField()
    private let matchStatusBadge = NSTextField(labelWithString: "")
    private let matchersStack = NSStackView()
    private let sourceAppsStack = NSStackView()

    private let bgCheck = NSButton(checkboxWithTitle: "Open in background", target: nil, action: nil)
    private let newWinCheck = NSButton(checkboxWithTitle: "Force new window", target: nil, action: nil)
    private let airDropCheck = NSButton(checkboxWithTitle: "Run only when coming from AirDrop", target: nil, action: nil)
    private let runOrderPopup = NSPopUpButton()
    private let transformCheck = NSButton(checkboxWithTitle: "Transform URL (JavaScript)", target: nil, action: nil)
    private var activeScriptSheet: ScriptEditorSheetController?

    init(
        rule: RoutingRule,
        browserService: BrowserService,
        ruleEngine: RuleEngine,
        onSave: @escaping (RoutingRule) -> Void
    ) {
        self.rule = rule
        self.browserService = browserService
        self.ruleEngine = ruleEngine
        self.onSave = onSave

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 590),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = rule.name.isEmpty ? "New Rule" : "Edit Rule"
        super.init(window: win)
        buildUI()
        rebuildMatchersUI()
        rebuildSourceAppsUI()
        updateLiveSampleTest()
    }

    required init?(coder: NSCoder) { nil }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 12
        mainStack.translatesAutoresizingMaskIntoConstraints = false

        // Basic info
        nameField.stringValue = rule.name
        nameField.placeholderString = "e.g. Work GitHub, Google Meet"
        nameField.widthAnchor.constraint(equalToConstant: 260).isActive = true

        SettingsUI.populateDestinationPopUp(
            destPopup,
            browserService: browserService,
            selected: rule.destination,
            includePrompt: true,
            includeCopyURL: true
        )
        destPopup.widthAnchor.constraint(equalToConstant: 260).isActive = true

        let basicCard = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Name", trailing: nameField),
            SettingsUI.makeRow(title: "Open in", trailing: destPopup)
        ])
        mainStack.addArrangedSubview(basicCard)
        basicCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // URL Matchers header + Add button
        let mHeaderRow = NSStackView()
        mHeaderRow.orientation = .horizontal
        mHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        let mTitle = SettingsUI.makeSectionHeader("URL Matchers (matches if ANY pattern matches)")
        let addMatcherBtn = NSButton(title: "+ Add Matcher", target: self, action: #selector(addMatcher))
        addMatcherBtn.bezelStyle = .rounded
        addMatcherBtn.controlSize = .small
        mHeaderRow.addArrangedSubview(mTitle)
        mHeaderRow.addArrangedSubview(NSView())
        mHeaderRow.addArrangedSubview(addMatcherBtn)
        mainStack.addArrangedSubview(mHeaderRow)
        mHeaderRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // Live Sample URL Tester
        let sampleRow = NSStackView()
        sampleRow.orientation = .horizontal
        sampleRow.spacing = 8
        sampleRow.translatesAutoresizingMaskIntoConstraints = false
        let sampleLbl = NSTextField(labelWithString: "Sample URL:")
        sampleLbl.font = NSFont.systemFont(ofSize: 11.5)
        sampleLbl.textColor = .secondaryLabelColor
        sampleURLField.stringValue = rule.sampleURL
        sampleURLField.placeholderString = "https://apple.com/mac"
        sampleURLField.font = NSFont.systemFont(ofSize: 12)
        sampleURLField.delegate = self
        matchStatusBadge.font = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        sampleRow.addArrangedSubview(sampleLbl)
        sampleRow.addArrangedSubview(sampleURLField)
        sampleRow.addArrangedSubview(matchStatusBadge)
        mainStack.addArrangedSubview(sampleRow)
        sampleRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        matchersStack.orientation = .vertical
        matchersStack.alignment = .leading
        matchersStack.spacing = 6
        matchersStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(matchersStack)
        matchersStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // Source Apps header + Add button
        let sHeaderRow = NSStackView()
        sHeaderRow.orientation = .horizontal
        sHeaderRow.translatesAutoresizingMaskIntoConstraints = false
        let sTitle = SettingsUI.makeSectionHeader("Source Apps (optional — AND with URL Matchers)")
        let addSourceBtn = NSButton(title: "+ Add Source App", target: self, action: #selector(addSourceApp))
        addSourceBtn.bezelStyle = .rounded
        addSourceBtn.controlSize = .small
        sHeaderRow.addArrangedSubview(sTitle)
        sHeaderRow.addArrangedSubview(NSView())
        sHeaderRow.addArrangedSubview(addSourceBtn)
        mainStack.addArrangedSubview(sHeaderRow)
        sHeaderRow.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        sourceAppsStack.orientation = .vertical
        sourceAppsStack.alignment = .leading
        sourceAppsStack.spacing = 4
        sourceAppsStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.addArrangedSubview(sourceAppsStack)
        sourceAppsStack.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // Advanced options card
        mainStack.addArrangedSubview(SettingsUI.makeSectionHeader("Advanced"))
        bgCheck.state = rule.openInBackground ? .on : .off
        newWinCheck.state = rule.forceNewWindow ? .on : .off
        airDropCheck.state = rule.airDropOnly ? .on : .off
        transformCheck.state = rule.transformEnabled ? .on : .off

        runOrderPopup.removeAllItems()
        for ord in RuleRunOrder.allCases {
            runOrderPopup.addItem(withTitle: ord.displayName)
        }
        if let idx = RuleRunOrder.allCases.firstIndex(of: rule.runOrder) {
            runOrderPopup.selectItem(at: idx)
        }

        let editScriptBtn = NSButton(title: "Edit Script…", target: self, action: #selector(editRuleScript))
        editScriptBtn.bezelStyle = .rounded
        editScriptBtn.controlSize = .small
        let transformRowTrailing = NSStackView(views: [transformCheck, editScriptBtn])
        transformRowTrailing.spacing = 8

        let advCard = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Open in background", subtitle: "Open URL without bringing the browser to the front", trailing: bgCheck),
            SettingsUI.makeRow(title: "Force new window", subtitle: "Open in a new window instead of a tab (where supported)", trailing: newWinCheck),
            SettingsUI.makeRow(title: "AirDrop only", subtitle: "Only match links received via AirDrop", trailing: airDropCheck),
            SettingsUI.makeRow(title: "Run", subtitle: "Priority relative to built-in Apps rules", trailing: runOrderPopup),
            SettingsUI.makeRow(title: "Transform URL", subtitle: "Run JavaScript after this rule matches", trailing: transformRowTrailing)
        ])
        bgCheck.title = ""
        newWinCheck.title = ""
        airDropCheck.title = ""
        transformCheck.title = ""
        mainStack.addArrangedSubview(advCard)
        advCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        // Scrollable container
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(mainStack)

        let scroll = NSScrollView()
        scroll.documentView = doc
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // Footer Cancel / Save
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false
        let cancelBtn = NSButton(title: "Cancel", target: self, action: #selector(cancelClicked))
        cancelBtn.keyEquivalent = "\u{1b}"
        let saveBtn = NSButton(title: "Save", target: self, action: #selector(saveClicked))
        saveBtn.bezelStyle = .rounded
        saveBtn.keyEquivalent = "\r"
        footer.addArrangedSubview(NSView())
        footer.addArrangedSubview(cancelBtn)
        footer.addArrangedSubview(saveBtn)

        content.addSubview(scroll)
        content.addSubview(footer)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -10),

            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            mainStack.topAnchor.constraint(equalTo: doc.topAnchor, constant: 4),
            mainStack.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -12),
            mainStack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 2),
            mainStack.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -2),

            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    private func rebuildMatchersUI() {
        for sub in matchersStack.arrangedSubviews {
            matchersStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if rule.urlMatchers.isEmpty {
            let empty = NSTextField(labelWithString: "No URL matchers — add a pattern or match by Source App.")
            empty.font = NSFont.systemFont(ofSize: 11.5)
            empty.textColor = .tertiaryLabelColor
            matchersStack.addArrangedSubview(empty)
            return
        }

        for (idx, matcher) in rule.urlMatchers.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 6
            row.translatesAutoresizingMaskIntoConstraints = false

            let kindPopup = NSPopUpButton()
            kindPopup.controlSize = .small
            kindPopup.tag = idx
            kindPopup.target = self
            kindPopup.action = #selector(matcherKindChanged(_:))
            for k in URLMatcherKind.allCases {
                kindPopup.addItem(withTitle: k.displayName)
            }
            if let kIdx = URLMatcherKind.allCases.firstIndex(of: matcher.kind) {
                kindPopup.selectItem(at: kIdx)
            }
            kindPopup.widthAnchor.constraint(equalToConstant: 170).isActive = true

            let patField = NSTextField(string: matcher.pattern)
            patField.placeholderString = matcher.kind == .regex ? "^github\\.com/org/.*" : "example.com"
            patField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            patField.tag = 1000 + idx
            patField.delegate = self

            let delBtn = NSButton(title: "✕", target: self, action: #selector(removeMatcher(_:)))
            delBtn.bezelStyle = .rounded
            delBtn.controlSize = .small
            delBtn.tag = idx

            row.addArrangedSubview(kindPopup)
            row.addArrangedSubview(patField)
            row.addArrangedSubview(delBtn)
            matchersStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: matchersStack.widthAnchor).isActive = true
        }
    }

    private func rebuildSourceAppsUI() {
        for sub in sourceAppsStack.arrangedSubviews {
            sourceAppsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if rule.sourceApps.isEmpty {
            let empty = NSTextField(labelWithString: "Any source app")
            empty.font = NSFont.systemFont(ofSize: 11.5)
            empty.textColor = .tertiaryLabelColor
            sourceAppsStack.addArrangedSubview(empty)
            return
        }

        for (idx, bid) in rule.sourceApps.enumerated() {
            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false

            let appName = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)?
                .deletingPathExtension().lastPathComponent ?? bid
            let label = NSTextField(labelWithString: "\(appName) (\(bid))")
            label.font = NSFont.systemFont(ofSize: 12)
            let delBtn = NSButton(title: "Remove", target: self, action: #selector(removeSourceApp(_:)))
            delBtn.bezelStyle = .rounded
            delBtn.controlSize = .small
            delBtn.tag = idx

            row.addArrangedSubview(label)
            row.addArrangedSubview(NSView())
            row.addArrangedSubview(delBtn)
            sourceAppsStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: sourceAppsStack.widthAnchor).isActive = true
        }
    }

    public func controlTextDidChange(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField else { return }
        if tf === sampleURLField {
            rule.sampleURL = tf.stringValue
        } else if tf.tag >= 1000 {
            let idx = tf.tag - 1000
            if idx < rule.urlMatchers.count {
                rule.urlMatchers[idx].pattern = tf.stringValue
            }
        }
        updateLiveSampleTest()
    }

    private func updateLiveSampleTest() {
        let raw = sampleURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), url.scheme != nil else {
            matchStatusBadge.textColor = .secondaryLabelColor
            matchStatusBadge.stringValue = "Enter full URL"
            return
        }
        if rule.urlMatchers.isEmpty {
            matchStatusBadge.textColor = .secondaryLabelColor
            matchStatusBadge.stringValue = "No URL matchers"
            return
        }
        for m in rule.urlMatchers where m.kind == .regex && !m.pattern.isEmpty {
            if let err = ruleEngine.validateRegex(m.pattern) {
                matchStatusBadge.textColor = .systemOrange
                matchStatusBadge.stringValue = "Invalid regex: \(err)"
                return
            }
        }
        let matched = rule.urlMatchers.contains { ruleEngine.matches(matcher: $0, url: url) }
        if matched {
            matchStatusBadge.textColor = .systemGreen
            matchStatusBadge.stringValue = "✓ Matches"
        } else {
            matchStatusBadge.textColor = .systemRed
            matchStatusBadge.stringValue = "✗ No match"
        }
    }

    @objc private func addMatcher() {
        rule.urlMatchers.append(URLMatcher(kind: .domain, pattern: ""))
        rebuildMatchersUI()
        updateLiveSampleTest()
    }

    @objc private func matcherKindChanged(_ sender: NSPopUpButton) {
        let idx = sender.tag
        let sel = sender.indexOfSelectedItem
        guard idx < rule.urlMatchers.count, sel >= 0, sel < URLMatcherKind.allCases.count else { return }
        rule.urlMatchers[idx].kind = URLMatcherKind.allCases[sel]
        updateLiveSampleTest()
    }

    @objc private func removeMatcher(_ sender: NSButton) {
        let idx = sender.tag
        guard idx < rule.urlMatchers.count else { return }
        rule.urlMatchers.remove(at: idx)
        rebuildMatchersUI()
        updateLiveSampleTest()
    }

    @objc private func addSourceApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url,
                  let bid = Bundle(url: url)?.bundleIdentifier, let self else { return }
            if !self.rule.sourceApps.contains(bid) {
                self.rule.sourceApps.append(bid)
                self.rebuildSourceAppsUI()
            }
        }
    }

    @objc private func removeSourceApp(_ sender: NSButton) {
        let idx = sender.tag
        guard idx < rule.sourceApps.count else { return }
        rule.sourceApps.remove(at: idx)
        rebuildSourceAppsUI()
    }

    @objc private func editRuleScript() {
        guard let win = window else { return }
        let sheet = ScriptEditorSheetController(
            title: "Rule URL Transform Script",
            initialScript: rule.transformScript,
            sampleURL: sampleURLField.stringValue,
            ruleEngine: ruleEngine
        ) { [weak self] newScript in
            self?.rule.transformScript = newScript
        }
        activeScriptSheet = sheet
        win.beginSheet(sheet.window!) { [weak self] _ in
            self?.activeScriptSheet = nil
        }
    }

    @objc private func cancelClicked() {
        if let parent = window?.sheetParent, let win = window {
            parent.endSheet(win, returnCode: .cancel)
        } else {
            close()
        }
    }

    @objc private func saveClicked() {
        rule.name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if rule.name.isEmpty {
            rule.name = rule.urlMatchers.first?.pattern.isEmpty == false
                ? rule.urlMatchers[0].pattern
                : (rule.sourceApps.first ?? "Unnamed Rule")
        }
        if let box = destPopup.selectedItem?.representedObject as? DestinationBox {
            rule.destination = box.destination
        }
        rule.sampleURL = sampleURLField.stringValue
        rule.openInBackground = (bgCheck.state == .on)
        rule.forceNewWindow = (newWinCheck.state == .on)
        rule.airDropOnly = (airDropCheck.state == .on)
        let orderIdx = runOrderPopup.indexOfSelectedItem
        if orderIdx >= 0 && orderIdx < RuleRunOrder.allCases.count {
            rule.runOrder = RuleRunOrder.allCases[orderIdx]
        }
        rule.transformEnabled = (transformCheck.state == .on)

        onSave(rule)
        if let parent = window?.sheetParent, let win = window {
            parent.endSheet(win, returnCode: .OK)
        } else {
            close()
        }
    }
}
