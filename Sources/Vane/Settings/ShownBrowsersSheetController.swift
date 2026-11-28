import AppKit
import Foundation
import UniformTypeIdentifiers
import VaneCore

@MainActor
final class ShownBrowsersSheetController: NSWindowController {
    private let configStore: ConfigStore
    private let browserService: BrowserService
    private let onDone: () -> Void

    private var entries: [ShownBrowserEntry] = []
    private let stackView = NSStackView()

    init(configStore: ConfigStore, browserService: BrowserService, onDone: @escaping () -> Void) {
        self.configStore = configStore
        self.browserService = browserService
        self.onDone = onDone

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Shown Browsers"
        super.init(window: win)
        entries = browserService.reconciledShownBrowsers(config: configStore.config)
        buildUI()
        rebuildRows()
    }

    required init?(coder: NSCoder) { nil }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let header = NSTextField(labelWithString: "Choose which browsers appear in the prompt and menu, reorder them, or assign a shortcut letter (a–z).")
        header.font = NSFont.systemFont(ofSize: 11.5)
        header.textColor = .secondaryLabelColor
        header.lineBreakMode = .byWordWrapping
        header.maximumNumberOfLines = 2
        header.translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false

        let docView = FlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stackView)

        let scroll = NSScrollView()
        scroll.documentView = docView
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false

        let addAppBtn = NSButton(title: "+ Add App…", target: self, action: #selector(addCustomApp))
        addAppBtn.bezelStyle = .rounded
        let doneBtn = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        doneBtn.bezelStyle = .rounded
        doneBtn.keyEquivalent = "\r"

        footer.addArrangedSubview(addAppBtn)
        footer.addArrangedSubview(NSView())
        footer.addArrangedSubview(doneBtn)

        content.addSubview(header)
        content.addSubview(scroll)
        content.addSubview(footer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),

            docView.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stackView.topAnchor.constraint(equalTo: docView.topAnchor, constant: 8),
            stackView.bottomAnchor.constraint(equalTo: docView.bottomAnchor, constant: -8),
            stackView.leadingAnchor.constraint(equalTo: docView.leadingAnchor, constant: 8),
            stackView.trailingAnchor.constraint(equalTo: docView.trailingAnchor, constant: -8),

            footer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            footer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            footer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14)
        ])
    }

    private func rebuildRows() {
        for sub in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        let catalogLookup = Dictionary(uniqueKeysWithValues: browserService.catalog.map { ($0.id, $0) })

        for (idx, entry) in entries.enumerated() {
            guard let item = catalogLookup[entry.id] else { continue }

            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false

            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(toggleVisible(_:)))
            check.state = entry.visible ? .on : .off
            check.tag = idx

            let iconView = NSImageView()
            iconView.image = browserService.icon(for: entry.destination, size: 22, showProfileBadge: true)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 22),
                iconView.heightAnchor.constraint(equalToConstant: 22)
            ])

            let label = NSTextField(labelWithString: item.displayName)
            label.font = NSFont.systemFont(ofSize: 13)
            label.lineBreakMode = .byTruncatingTail
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)

            let keyPopup = NSPopUpButton()
            keyPopup.controlSize = .small
            keyPopup.tag = idx
            keyPopup.target = self
            keyPopup.action = #selector(shortcutChanged(_:))
            keyPopup.addItem(withTitle: "—")
            for scalar in UnicodeScalar("a").value...UnicodeScalar("z").value {
                if let u = UnicodeScalar(scalar) {
                    keyPopup.addItem(withTitle: String(u))
                }
            }
            if let k = entry.shortcutKey?.lowercased(), !k.isEmpty {
                keyPopup.selectItem(withTitle: k)
            } else {
                keyPopup.selectItem(at: 0)
            }
            keyPopup.widthAnchor.constraint(equalToConstant: 56).isActive = true

            let upBtn = NSButton(title: "↑", target: self, action: #selector(moveEntryUp(_:)))
            upBtn.bezelStyle = .rounded
            upBtn.controlSize = .small
            upBtn.tag = idx
            upBtn.isEnabled = idx > 0

            let downBtn = NSButton(title: "↓", target: self, action: #selector(moveEntryDown(_:)))
            downBtn.bezelStyle = .rounded
            downBtn.controlSize = .small
            downBtn.tag = idx
            downBtn.isEnabled = idx < entries.count - 1

            row.addArrangedSubview(check)
            row.addArrangedSubview(iconView)
            row.addArrangedSubview(label)
            row.addArrangedSubview(keyPopup)
            row.addArrangedSubview(upBtn)
            row.addArrangedSubview(downBtn)

            stackView.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
        }
    }

    @objc private func toggleVisible(_ sender: NSButton) {
        let idx = sender.tag
        guard idx < entries.count else { return }
        entries[idx].visible = (sender.state == .on)
    }

    @objc private func shortcutChanged(_ sender: NSPopUpButton) {
        let idx = sender.tag
        guard idx < entries.count else { return }
        let title = sender.titleOfSelectedItem ?? "—"
        entries[idx].shortcutKey = (title == "—") ? nil : title
    }

    @objc private func moveEntryUp(_ sender: NSButton) {
        let idx = sender.tag
        guard idx > 0 && idx < entries.count else { return }
        entries.swapAt(idx, idx - 1)
        rebuildRows()
    }

    @objc private func moveEntryDown(_ sender: NSButton) {
        let idx = sender.tag
        guard idx >= 0 && idx + 1 < entries.count else { return }
        entries.swapAt(idx, idx + 1)
        rebuildRows()
    }

    @objc private func addCustomApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.begin { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            self.configStore.update { cfg in
                if !cfg.customAppPaths.contains(url.path) {
                    cfg.customAppPaths.append(url.path)
                }
            }
            self.browserService.refresh(customAppPaths: self.configStore.config.customAppPaths)
            self.entries = self.browserService.reconciledShownBrowsers(config: self.configStore.config)
            // Enable the newly added app
            if let bid = Bundle(url: url)?.bundleIdentifier,
               let idx = self.entries.firstIndex(where: { $0.destination == .app(bundleID: bid) }) {
                self.entries[idx].visible = true
            }
            self.rebuildRows()
        }
    }

    @objc private func doneClicked() {
        configStore.update { cfg in
            cfg.shownBrowsers = entries
        }
        onDone()
        if let parent = window?.sheetParent, let win = window {
            parent.endSheet(win, returnCode: .OK)
        } else {
            close()
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
