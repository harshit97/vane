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
        selectedIndex: Int = 0,
        controlSize: NSControl.ControlSize = .regular,
        onSelect: @escaping (Int) -> Void
    ) -> NSPopUpButton {
        let pop = NSPopUpButton()
        pop.controlSize = controlSize
        pop.addItems(withTitles: titles)
        if pop.numberOfItems > 0 {
            pop.selectItem(at: max(0, min(selectedIndex, pop.numberOfItems - 1)))
        }
        bind(pop) { [weak pop] in
            guard let pop else { return }
            onSelect(pop.indexOfSelectedItem)
        }
        return pop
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

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 14),
            leftStack.topAnchor.constraint(equalTo: row.topAnchor, constant: 10),
            leftStack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -10),

            trailing.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -14),
            trailing.centerYAnchor.constraint(equalTo: row.centerYAnchor),

            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: trailing.leadingAnchor, constant: -12)
        ])
        return row
    }

    static func populateDestinationPopUp(
        _ popup: NSPopUpButton,
        browserService: BrowserService,
        selected: Destination?,
        defaultTitle: String? = nil,
        desktopApp: (name: String, bundleID: String)? = nil
    ) {
        let menu = NSMenu()

        func addItem(title: String, dest: Destination?, image: NSImage?) {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.representedObject = dest
            item.image = image
            menu.addItem(item)
        }

        if let defaultTitle {
            addItem(
                title: defaultTitle,
                dest: nil,
                image: NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
            )
            menu.addItem(.separator())
        }

        if let desktopApp {
            let appDest = Destination.app(bundleID: desktopApp.bundleID)
            addItem(
                title: "\(desktopApp.name) (Desktop App)",
                dest: appDest,
                image: browserService.icon(for: appDest, size: 16, showProfileBadge: false)
            )
            menu.addItem(.separator())
        }

        addItem(
            title: "Prompt",
            dest: .prompt,
            image: NSImage(systemSymbolName: "list.bullet", accessibilityDescription: nil)
        )
        menu.addItem(.separator())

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

        popup.menu = menu
        popup.selectItem(at: menu.items.firstIndex { $0.representedObject as? Destination == selected } ?? 0)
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
