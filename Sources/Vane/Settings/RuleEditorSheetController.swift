import AppKit
import Foundation
import UniformTypeIdentifiers
import VaneCore

@MainActor
final class RuleEditorSheetController: NSWindowController, NSTextFieldDelegate {
    private struct EditableMatcher {
        let id = UUID()
        var matcher: URLMatcher
    }

    private struct EditableSourceApp {
        let id = UUID()
        var bundleID: String
    }

    private let browserService: BrowserService
    private let ruleEngine: RuleEngine
    private var rule: RoutingRule
    private var editableMatchers: [EditableMatcher]
    private var editableSourceApps: [EditableSourceApp]
    private var matcherFieldsByID: [UUID: NSTextField] = [:]
    private let onSave: (RoutingRule) -> Void

    private let nameField = NSTextField()
    private let destPopup = NSPopUpButton()
    private let sampleURLField = NSTextField()
    private let matchStatusBadge = NSTextField(labelWithString: "")
    private let matchersStack = NSStackView()
    private let sourceAppsStack = NSStackView()

    private let bgCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let newWinCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let airDropCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let runOrderPopup = NSPopUpButton()
    private let transformCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var activeScriptSheet: ScriptEditorSheetController?

    init(
        rule: RoutingRule,
        browserService: BrowserService,
        ruleEngine: RuleEngine,
        onSave: @escaping (RoutingRule) -> Void
    ) {
        self.rule = rule
        self.editableMatchers = rule.urlMatchers.map { EditableMatcher(matcher: $0) }
        self.editableSourceApps = rule.sourceApps.map { EditableSourceApp(bundleID: $0) }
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
        let addMatcherBtn = SettingsUI.button(title: "+ Add Matcher", controlSize: .small) { [weak self] in
            guard let self else { return }
            self.editableMatchers.append(EditableMatcher(matcher: URLMatcher(kind: .domain, pattern: "")))
            self.rebuildMatchersUI()
            self.updateLiveSampleTest()
        }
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
        let addSourceBtn = SettingsUI.button(title: "+ Add Source App", controlSize: .small) { [weak self] in
            self?.addSourceApp()
        }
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

        let editScriptBtn = SettingsUI.button(title: "Edit Script…", controlSize: .small) { [weak self] in
            self?.editRuleScript()
        }
        let transformRowTrailing = NSStackView(views: [transformCheck, editScriptBtn])
        transformRowTrailing.spacing = 8

        let advCard = SettingsUI.makeCard(rows: [
            SettingsUI.makeRow(title: "Open in background", subtitle: "Open URL without bringing the browser to the front", trailing: bgCheck),
            SettingsUI.makeRow(title: "Force new window", subtitle: "Open in a new window instead of a tab (where supported)", trailing: newWinCheck),
            SettingsUI.makeRow(title: "AirDrop only", subtitle: "Only match links received via AirDrop", trailing: airDropCheck),
            SettingsUI.makeRow(title: "Run", subtitle: "Priority relative to built-in Apps rules", trailing: runOrderPopup),
            SettingsUI.makeRow(title: "Transform URL", subtitle: "Run JavaScript after this rule matches", trailing: transformRowTrailing)
        ])
        mainStack.addArrangedSubview(advCard)
        advCard.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true

        let scroll = SettingsUI.makeScrollable(mainStack, insets: NSEdgeInsets(top: 4, left: 2, bottom: 12, right: 2))
        scroll.translatesAutoresizingMaskIntoConstraints = false

        // Footer Cancel / Save
        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false
        let cancelBtn = SettingsUI.button(title: "Cancel") { [weak self] in
            self?.dismissSheet(save: false)
        }
        cancelBtn.keyEquivalent = "\u{1b}"
        let saveBtn = SettingsUI.button(title: "Save") { [weak self] in
            self?.saveClicked()
        }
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

            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12)
        ])
    }

    private func rebuildMatchersUI() {
        matcherFieldsByID.removeAll()
        for sub in matchersStack.arrangedSubviews {
            matchersStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if editableMatchers.isEmpty {
            let empty = NSTextField(labelWithString: "No URL matchers — add a pattern or match by Source App.")
            empty.font = NSFont.systemFont(ofSize: 11.5)
            empty.textColor = .tertiaryLabelColor
            matchersStack.addArrangedSubview(empty)
            return
        }

        let kinds = URLMatcherKind.allCases
        for item in editableMatchers {
            let rowID = item.id
            let matcher = item.matcher

            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 6
            row.translatesAutoresizingMaskIntoConstraints = false

            let patField = NSTextField(string: matcher.pattern)
            patField.placeholderString = Self.placeholder(for: matcher.kind)
            patField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            patField.delegate = self
            matcherFieldsByID[rowID] = patField

            let kindPopup = SettingsUI.popup(
                titles: kinds.map(\.displayName),
                selectedIndex: kinds.firstIndex(of: matcher.kind) ?? 0,
                controlSize: .small
            ) { [weak self, weak patField] sel in
                guard let self, sel >= 0 && sel < kinds.count,
                      let idx = self.editableMatchers.firstIndex(where: { $0.id == rowID }) else { return }
                let newKind = kinds[sel]
                self.editableMatchers[idx].matcher.kind = newKind
                patField?.placeholderString = Self.placeholder(for: newKind)
                self.updateLiveSampleTest()
            }
            kindPopup.widthAnchor.constraint(equalToConstant: 170).isActive = true

            let delBtn = SettingsUI.button(title: "✕", controlSize: .small) { [weak self] in
                guard let self else { return }
                self.editableMatchers.removeAll { $0.id == rowID }
                self.rebuildMatchersUI()
                self.updateLiveSampleTest()
            }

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

        if editableSourceApps.isEmpty {
            let empty = NSTextField(labelWithString: "Any source app")
            empty.font = NSFont.systemFont(ofSize: 11.5)
            empty.textColor = .tertiaryLabelColor
            sourceAppsStack.addArrangedSubview(empty)
            return
        }

        for item in editableSourceApps {
            let rowID = item.id
            let bid = item.bundleID

            let row = NSStackView()
            row.orientation = .horizontal
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false

            let appName = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid)?
                .deletingPathExtension().lastPathComponent ?? bid
            let label = NSTextField(labelWithString: "\(appName) (\(bid))")
            label.font = NSFont.systemFont(ofSize: 12)
            let delBtn = SettingsUI.button(title: "Remove", controlSize: .small) { [weak self] in
                guard let self else { return }
                self.editableSourceApps.removeAll { $0.id == rowID }
                self.rebuildSourceAppsUI()
            }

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
        } else if let (rowID, _) = matcherFieldsByID.first(where: { $0.value === tf }),
                  let idx = editableMatchers.firstIndex(where: { $0.id == rowID }) {
            editableMatchers[idx].matcher.pattern = tf.stringValue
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
        if editableMatchers.isEmpty {
            matchStatusBadge.textColor = .secondaryLabelColor
            matchStatusBadge.stringValue = "No URL matchers"
            return
        }

        var invalidErrors: [String] = []
        var matchedAny = false
        for item in editableMatchers {
            let m = item.matcher
            if m.kind == .regex && !m.pattern.isEmpty, let err = ruleEngine.validateRegex(m.pattern) {
                invalidErrors.append(err)
                continue
            }
            if ruleEngine.matches(matcher: m, url: url) {
                matchedAny = true
            }
        }

        if matchedAny {
            if invalidErrors.isEmpty {
                matchStatusBadge.textColor = .systemGreen
                matchStatusBadge.stringValue = "✓ Matches"
            } else {
                matchStatusBadge.textColor = .systemOrange
                let noun = invalidErrors.count == 1 ? "regex" : "regexes"
                matchStatusBadge.stringValue = "✓ Matches (\(invalidErrors.count) invalid \(noun))"
            }
        } else if let firstError = invalidErrors.first {
            matchStatusBadge.textColor = .systemOrange
            matchStatusBadge.stringValue = "Invalid regex: \(firstError)"
        } else {
            matchStatusBadge.textColor = .systemRed
            matchStatusBadge.stringValue = "✗ No match"
        }
    }

    private func addSourceApp() {
        guard let win = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let url = panel.url,
                  let bid = Bundle(url: url)?.bundleIdentifier, let self else { return }
            if !self.editableSourceApps.contains(where: { $0.bundleID == bid }) {
                self.editableSourceApps.append(EditableSourceApp(bundleID: bid))
                self.rebuildSourceAppsUI()
            }
        }
    }

    private func editRuleScript() {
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

    private func saveClicked() {
        for item in editableMatchers where item.matcher.kind == .regex && !item.matcher.pattern.isEmpty {
            if let err = ruleEngine.validateRegex(item.matcher.pattern) {
                SettingsUI.presentErrorSheet(
                    on: window,
                    title: "Invalid regular expression",
                    message: "Fix “\(item.matcher.pattern)” before saving:\n\(err)"
                )
                return
            }
        }

        rule.urlMatchers = editableMatchers.map(\.matcher)
        rule.sourceApps = editableSourceApps.map(\.bundleID)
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
        dismissSheet(save: true)
    }

    private func dismissSheet(save: Bool) {
        if let parent = window?.sheetParent, let win = window {
            parent.endSheet(win, returnCode: save ? .OK : .cancel)
        } else {
            close()
        }
    }

    private static func placeholder(for kind: URLMatcherKind) -> String {
        switch kind {
        case .domain: return "example.com"
        case .hostname: return "app.example.com"
        case .urlPrefix: return "https://github.com/org/"
        case .urlContains: return "/pull/"
        case .regex: return "^github\\.com/org/.*"
        }
    }
}
