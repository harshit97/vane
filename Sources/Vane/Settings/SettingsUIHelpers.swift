import AppKit
import Foundation
import ObjectiveC
import VaneCore

// MARK: - Closure-Backed Control Support

private var actionTrampolineKey: UInt8 = 0

@MainActor
private final class ActionTrampoline: NSObject {
    let handler: () -> Void

    init(_ handler: @escaping () -> Void) {
        self.handler = handler
    }

    @objc func invoke(_ sender: Any?) {
        handler()
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

private final class AppearanceAwareCardBox: NSBox {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            fillColor = NSColor.controlBackgroundColor.withAlphaComponent(0.65)
            borderColor = NSColor.separatorColor.withAlphaComponent(0.45)
        }
    }
}

// MARK: - Native Grouped Settings Card & Control Helpers

@MainActor
enum SettingsUI {
    static func bind(_ control: NSControl, _ handler: @escaping () -> Void) {
        let trampoline = ActionTrampoline(handler)
        control.target = trampoline
        control.action = #selector(ActionTrampoline.invoke(_:))
        objc_setAssociatedObject(control, &actionTrampolineKey, trampoline, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func checkbox(isOn: Bool, title: String = "", onToggle: @escaping (Bool) -> Void) -> NSButton {
        let btn = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        btn.state = isOn ? .on : .off
        bind(btn) { [weak btn] in
            guard let btn else { return }
            onToggle(btn.state == .on)
        }
        return btn
    }

    static func button(
        title: String,
        controlSize: NSControl.ControlSize = .regular,
        onClick: @escaping () -> Void
    ) -> NSButton {
        let btn = NSButton(title: title, target: nil, action: nil)
        btn.bezelStyle = .rounded
        btn.controlSize = controlSize
        bind(btn, onClick)
        return btn
    }

    static func popup(
        titles: [String],
        images: [NSImage?]? = nil,
        selectedIndex: Int = 0,
        controlSize: NSControl.ControlSize = .regular,
        onSelect: @escaping (Int) -> Void
    ) -> NSPopUpButton {
        let pop = NSPopUpButton()
        pop.controlSize = controlSize
        for (idx, title) in titles.enumerated() {
            pop.addItem(withTitle: title)
            if let images, idx < images.count {
                pop.lastItem?.image = images[idx]
            }
        }
        if pop.numberOfItems > 0 {
            pop.selectItem(at: max(0, min(selectedIndex, pop.numberOfItems - 1)))
        }
        bind(pop) { [weak pop] in
            guard let pop else { return }
            onSelect(pop.indexOfSelectedItem)
        }
        return pop
    }

    static func segmented(
        labels: [String],
        selectedIndex: Int,
        onSelect: @escaping (Int) -> Void
    ) -> NSSegmentedControl {
        let seg = NSSegmentedControl(labels: labels, trackingMode: .selectOne, target: nil, action: nil)
        if !labels.isEmpty {
            seg.selectedSegment = max(0, min(selectedIndex, labels.count - 1))
        }
        bind(seg) { [weak seg] in
            guard let seg else { return }
            onSelect(seg.selectedSegment)
        }
        return seg
    }

    static func makeScrollable(
        _ view: NSView,
        insets: NSEdgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 16, right: 18)
    ) -> NSScrollView {
        view.translatesAutoresizingMaskIntoConstraints = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(view)

        let scroll = NSScrollView()
        scroll.documentView = doc
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            view.topAnchor.constraint(equalTo: doc.topAnchor, constant: insets.top),
            view.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -insets.bottom),
            view.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: insets.left),
            view.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -insets.right)
        ])
        return scroll
    }

    static func makeSectionHeader(_ title: String) -> NSTextField {
        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    static func makeCard(rows: [NSView]) -> NSView {
        let card = AppearanceAwareCardBox()
        card.boxType = .custom
        card.cornerRadius = 10
        card.borderWidth = 0.75
        card.contentViewMargins = .zero
        card.applyColors()
        card.translatesAutoresizingMaskIntoConstraints = false

        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false

        for (idx, row) in rows.enumerated() {
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            if idx < rows.count - 1 {
                let sep = NSBox()
                sep.boxType = .separator
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                NSLayoutConstraint.activate([
                    sep.leadingAnchor.constraint(equalTo: stack.leadingAnchor, constant: 14),
                    sep.trailingAnchor.constraint(equalTo: stack.trailingAnchor, constant: -14)
                ])
            }
        }

        let content = card.contentView ?? card
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 2),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -2),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        return card
    }

    static func makeRow(
        title: String,
        subtitle: String? = nil,
        maxSubtitleLines: Int = 2,
        helpTooltip: String? = nil,
        trailing: NSView
    ) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false

        let leftStack = NSStackView()
        leftStack.orientation = .vertical
        leftStack.alignment = .leading
        leftStack.spacing = 2
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        titleLabel.textColor = .labelColor
        leftStack.addArrangedSubview(titleLabel)

        if let subtitle, !subtitle.isEmpty {
            let subLabel = NSTextField(wrappingLabelWithString: subtitle)
            subLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            subLabel.textColor = .secondaryLabelColor
            subLabel.maximumNumberOfLines = maxSubtitleLines
            leftStack.addArrangedSubview(subLabel)
        }

        trailing.translatesAutoresizingMaskIntoConstraints = false
        trailing.setContentHuggingPriority(.required, for: .horizontal)
        trailing.setContentCompressionResistancePriority(.required, for: .horizontal)

        row.addSubview(leftStack)
        row.addSubview(trailing)

        var constraints: [NSLayoutConstraint] = [
            leftStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            leftStack.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
            leftStack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -10),

            trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
            trailing.centerYAnchor.constraint(equalTo: row.centerYAnchor)
        ]

        if let helpTooltip, !helpTooltip.isEmpty {
            let helpIcon = NSImageView()
            helpIcon.image = NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: "Help")
            helpIcon.contentTintColor = .tertiaryLabelColor
            helpIcon.toolTip = helpTooltip
            helpIcon.translatesAutoresizingMaskIntoConstraints = false
            row.addSubview(helpIcon)
            constraints.append(contentsOf: [
                helpIcon.widthAnchor.constraint(equalToConstant: 15),
                helpIcon.heightAnchor.constraint(equalToConstant: 15),
                helpIcon.trailingAnchor.constraint(equalTo: trailing.leadingAnchor, constant: -8),
                helpIcon.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                leftStack.trailingAnchor.constraint(lessThanOrEqualTo: helpIcon.leadingAnchor, constant: -10)
            ])
        } else {
            constraints.append(leftStack.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -12))
        }

        NSLayoutConstraint.activate(constraints)
        return row
    }

    static func populateDestinationMenu(
        _ menu: NSMenu,
        browserService: BrowserService,
        selected: Destination?,
        includePrompt: Bool = true,
        includeCopyURL: Bool = false,
        includeDefaultPlaceholder: String? = nil,
        extraAppDestination: (name: String, bundleID: String)? = nil
    ) -> Int {
        menu.removeAllItems()

        func addItem(title: String, dest: Destination?, image: NSImage?) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = dest.map { DestinationBox($0) }
            item.image = image
            menu.addItem(item)
        }

        if let placeholder = includeDefaultPlaceholder {
            addItem(
                title: placeholder,
                dest: nil,
                image: NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
            )
            menu.addItem(.separator())
        }

        if let extra = extraAppDestination {
            let appDest = Destination.app(bundleID: extra.bundleID)
            addItem(
                title: "\(extra.name) (Desktop App)",
                dest: appDest,
                image: browserService.icon(for: appDest, size: 16, showProfileBadge: false)
            )
            menu.addItem(.separator())
        }

        if includePrompt {
            addItem(
                title: "Prompt",
                dest: .prompt,
                image: NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
            )
            menu.addItem(.separator())
        }

        // Standard browsers & profiles
        for item in browserService.catalog where !item.isPrivate {
            addItem(
                title: item.displayName,
                dest: item.destination,
                image: browserService.icon(for: item.destination, size: 16, showProfileBadge: true)
            )
        }

        // Private browsing section
        let privateItems = browserService.catalog.filter(\.isPrivate)
        if !privateItems.isEmpty {
            menu.addItem(.separator())
            let privHeader = NSMenuItem(title: "Private Browsing", action: nil, keyEquivalent: "")
            privHeader.isEnabled = false
            menu.addItem(privHeader)
            for item in privateItems {
                addItem(
                    title: item.displayName,
                    dest: item.destination,
                    image: browserService.icon(for: item.destination, size: 16, showProfileBadge: false)
                )
            }
        }

        if includeCopyURL {
            menu.addItem(.separator())
            addItem(
                title: "Copy URL",
                dest: .copyURL,
                image: NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            )
        }

        guard let selected,
              let idx = menu.items.firstIndex(where: { ($0.representedObject as? DestinationBox)?.destination == selected }) else {
            return 0
        }
        return idx
    }

    static func populateDestinationPopUp(
        _ popup: NSPopUpButton,
        browserService: BrowserService,
        selected: Destination?,
        includePrompt: Bool = true,
        includeCopyURL: Bool = false,
        includeDefaultPlaceholder: String? = nil,
        extraAppDestination: (name: String, bundleID: String)? = nil
    ) {
        let menu = popup.menu ?? NSMenu()
        let selectedIndex = populateDestinationMenu(
            menu,
            browserService: browserService,
            selected: selected,
            includePrompt: includePrompt,
            includeCopyURL: includeCopyURL,
            includeDefaultPlaceholder: includeDefaultPlaceholder,
            extraAppDestination: extraAppDestination
        )
        if popup.menu !== menu {
            popup.menu = menu
        }
        if popup.numberOfItems > 0 {
            popup.selectItem(at: min(selectedIndex, popup.numberOfItems - 1))
        }
    }

    static func presentErrorSheet(on window: NSWindow?, title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

// MARK: - Lazy Destination PopUpButton (Defers Full NSMenu Construction Until Click)

@MainActor
final class LazyDestinationPopUpButton: NSPopUpButton, NSMenuDelegate {
    private let browserService: BrowserService
    private let includePrompt: Bool
    private let includeCopyURL: Bool
    private let includeDefaultPlaceholder: String?
    private let extraAppDestination: (name: String, bundleID: String)?
    private var selectedDestination: Destination?
    private var isMenuExpanded = false

    init(
        browserService: BrowserService,
        selected: Destination?,
        includePrompt: Bool = true,
        includeCopyURL: Bool = false,
        includeDefaultPlaceholder: String? = nil,
        extraAppDestination: (name: String, bundleID: String)? = nil
    ) {
        self.browserService = browserService
        self.selectedDestination = selected
        self.includePrompt = includePrompt
        self.includeCopyURL = includeCopyURL
        self.includeDefaultPlaceholder = includeDefaultPlaceholder
        self.extraAppDestination = extraAppDestination
        super.init(frame: .zero, pullsDown: false)

        let menu = NSMenu()
        menu.delegate = self
        self.menu = menu
        populateCollapsedSelection()
    }

    required init?(coder: NSCoder) { nil }

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        // Capture newly chosen destination before menuDidClose collapses back to 1 item.
        if let box = selectedItem?.representedObject as? DestinationBox {
            selectedDestination = box.destination
        } else {
            selectedDestination = nil
        }
        return super.sendAction(action, to: target)
    }

    private func populateCollapsedSelection() {
        guard let menu else { return }
        menu.removeAllItems()
        let item = NSMenuItem(title: currentDisplayTitle(), action: nil, keyEquivalent: "")
        item.representedObject = selectedDestination.map { DestinationBox($0) }
        item.image = currentDisplayImage()
        menu.addItem(item)
        selectItem(at: 0)
        isMenuExpanded = false
    }

    private func currentDisplayTitle() -> String {
        guard let dest = selectedDestination else {
            return includeDefaultPlaceholder ?? "Default"
        }
        if let extra = extraAppDestination, dest == .app(bundleID: extra.bundleID) {
            return "\(extra.name) (Desktop App)"
        }
        return browserService.displayName(for: dest)
    }

    private func currentDisplayImage() -> NSImage? {
        guard let dest = selectedDestination else {
            return NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
        }
        return browserService.icon(for: dest, size: 16, showProfileBadge: true)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard !isMenuExpanded else { return }
        isMenuExpanded = true
        let selectedIndex = SettingsUI.populateDestinationMenu(
            menu,
            browserService: browserService,
            selected: selectedDestination,
            includePrompt: includePrompt,
            includeCopyURL: includeCopyURL,
            includeDefaultPlaceholder: includeDefaultPlaceholder,
            extraAppDestination: extraAppDestination
        )
        if numberOfItems > 0 {
            selectItem(at: min(selectedIndex, numberOfItems - 1))
        }
    }

    func menuDidClose(_ menu: NSMenu) {
        // Defer collapsing until after AppKit finishes dispatching sendAction(_:to:) for the clicked item.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isMenuExpanded else { return }
            if let box = self.selectedItem?.representedObject as? DestinationBox {
                self.selectedDestination = box.destination
            } else {
                self.selectedDestination = nil
            }
            self.populateCollapsedSelection()
        }
    }
}

// MARK: - Global Hotkey Recorder Button

@MainActor
final class ShortcutRecorderButton: NSButton {
    private static weak var activeRecorder: ShortcutRecorderButton?

    private var isRecording = false
    private var monitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    var spec: HotkeySpec? {
        didSet { updateTitle() }
    }
    var onChange: ((HotkeySpec?) -> Void)?

    init(spec: HotkeySpec?) {
        self.spec = spec
        super.init(frame: .zero)
        bezelStyle = .rounded
        controlSize = .small
        target = self
        action = #selector(toggleRecord)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true
        setAccessibilityHelp("Click to record a shortcut, or click the × on the right to clear it.")
        updateTitle()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let m = monitor {
            NSEvent.removeMonitor(m)
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil && isRecording {
            stopRecording()
        }
    }

    private func updateTitle() {
        if isRecording {
            title = "Type Shortcut… (Esc)"
        } else if let spec {
            title = "\(spec.displayString)  ✕"
        } else {
            title = "Record Shortcut"
        }
    }

    @objc private func toggleRecord() {
        if isRecording {
            stopRecording()
            return
        }

        // Clicking the trailing ✕ clears the assigned shortcut directly.
        if spec != nil, let event = NSApp.currentEvent, event.type == .leftMouseUp {
            let localPt = convert(event.locationInWindow, from: nil)
            if localPt.x >= bounds.maxX - 28 {
                spec = nil
                onChange?(nil)
                return
            }
        }

        if let other = Self.activeRecorder, other !== self {
            other.stopRecording()
        }
        Self.activeRecorder = self
        isRecording = true
        updateTitle()

        if let win = window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: win,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.stopRecording()
                }
            }
        }

        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 { // Escape cancels
                self.stopRecording()
                return nil
            }
            if event.keyCode == 51 || event.keyCode == 117 { // Delete clears
                self.spec = nil
                self.onChange?(nil)
                self.stopRecording()
                return nil
            }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard !flags.isEmpty else {
                NSSound.beep()
                return nil
            }
            let carbonMods = GlobalHotkeyManager.carbonModifiers(from: flags)
            let display = GlobalHotkeyManager.displayString(
                keyCode: UInt32(event.keyCode),
                modifiers: flags,
                characters: event.charactersIgnoringModifiers
            )
            let newSpec = HotkeySpec(keyCode: UInt32(event.keyCode), carbonModifiers: carbonMods, displayString: display)
            self.spec = newSpec
            self.onChange?(newSpec)
            self.stopRecording()
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if Self.activeRecorder === self {
            Self.activeRecorder = nil
        }
        if let m = monitor {
            NSEvent.removeMonitor(m)
            monitor = nil
        }
        if let obs = resignKeyObserver {
            NotificationCenter.default.removeObserver(obs)
            resignKeyObserver = nil
        }
        updateTitle()
    }
}

// MARK: - JavaScript URL Transform Editor Sheet

@MainActor
final class ScriptEditorSheetController: NSWindowController, NSWindowDelegate {
    private let ruleEngine: RuleEngine
    private var scriptTextView = NSTextView()
    private let sampleURLField = NSTextField(string: "https://example.com/path?utm_source=test")
    private let outputLabel = NSTextField(wrappingLabelWithString: "")
    private let onSave: (String) -> Void
    private var didReleaseContext = false

    init(title: String, initialScript: String, sampleURL: String, ruleEngine: RuleEngine, onSave: @escaping (String) -> Void) {
        self.ruleEngine = ruleEngine
        self.onSave = onSave

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 390),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        super.init(window: win)
        win.delegate = self

        if !sampleURL.isEmpty {
            sampleURLField.stringValue = sampleURL
        }
        buildUI(initialScript: initialScript)
    }

    required init?(coder: NSCoder) { nil }

    private func releaseJSContextIfNeeded() {
        guard !didReleaseContext else { return }
        didReleaseContext = true
        ruleEngine.transformer.releaseIfUnused()
    }

    func windowWillClose(_ notification: Notification) {
        releaseJSContextIfNeeded()
    }

    private func buildUI(initialScript: String) {
        guard let content = window?.contentView else { return }

        let hint = NSTextField(wrappingLabelWithString: "Modify $.url (WHATWG URL object) or assign $.url = new URL('...'). $.sourceApp holds the sender bundle ID.")
        hint.font = NSFont.systemFont(ofSize: 11.5)
        hint.textColor = .secondaryLabelColor
        hint.translatesAutoresizingMaskIntoConstraints = false

        scriptTextView.isEditable = true
        scriptTextView.isAutomaticQuoteSubstitutionEnabled = false
        scriptTextView.isAutomaticDashSubstitutionEnabled = false
        scriptTextView.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        scriptTextView.string = initialScript.isEmpty
            ? "// Example:\n// $.url.hostname = 'xcancel.com';\n"
            : initialScript

        let scroll = NSScrollView()
        scroll.documentView = scriptTextView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let testRow = NSStackView()
        testRow.orientation = .horizontal
        testRow.spacing = 8
        testRow.translatesAutoresizingMaskIntoConstraints = false

        sampleURLField.placeholderString = "Sample URL to test"
        let runBtn = SettingsUI.button(title: "Run") { [weak self] in
            self?.runTest()
        }
        testRow.addArrangedSubview(sampleURLField)
        testRow.addArrangedSubview(runBtn)

        outputLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        outputLabel.textColor = .secondaryLabelColor
        outputLabel.translatesAutoresizingMaskIntoConstraints = false

        let btnRow = NSStackView()
        btnRow.orientation = .horizontal
        btnRow.spacing = 8
        btnRow.translatesAutoresizingMaskIntoConstraints = false
        let cancelBtn = SettingsUI.button(title: "Cancel") { [weak self] in
            self?.dismissSheet(save: false)
        }
        cancelBtn.keyEquivalent = "\u{1b}"
        let saveBtn = SettingsUI.button(title: "Save") { [weak self] in
            self?.dismissSheet(save: true)
        }
        saveBtn.keyEquivalent = "\r"
        btnRow.addArrangedSubview(NSView())
        btnRow.addArrangedSubview(cancelBtn)
        btnRow.addArrangedSubview(saveBtn)

        content.addSubview(hint)
        content.addSubview(scroll)
        content.addSubview(testRow)
        content.addSubview(outputLabel)
        content.addSubview(btnRow)

        NSLayoutConstraint.activate([
            hint.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            hint.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            hint.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: hint.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: testRow.topAnchor, constant: -10),

            testRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            testRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            testRow.bottomAnchor.constraint(equalTo: outputLabel.topAnchor, constant: -6),

            outputLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            outputLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            outputLabel.bottomAnchor.constraint(equalTo: btnRow.topAnchor, constant: -12),
            outputLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 24),

            btnRow.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            btnRow.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            btnRow.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
    }

    private func runTest() {
        guard let url = URL(string: sampleURLField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            outputLabel.textColor = .systemRed
            outputLabel.stringValue = "Invalid sample URL"
            return
        }
        let result = ruleEngine.transformer.transform(url: url, script: scriptTextView.string)
        if let err = result.errorMessage {
            outputLabel.textColor = .systemRed
            outputLabel.stringValue = "Error: \(err)"
        } else {
            outputLabel.textColor = result.changed ? .systemGreen : .secondaryLabelColor
            outputLabel.stringValue = (result.changed ? "Output: " : "Unchanged: ") + result.url.absoluteString
        }
    }

    private func dismissSheet(save: Bool) {
        releaseJSContextIfNeeded()
        if save {
            onSave(scriptTextView.string)
        }
        if let parent = window?.sheetParent, let win = window {
            parent.endSheet(win, returnCode: save ? .OK : .cancel)
        } else {
            close()
        }
    }
}
