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
    private var pendingCustomAppPaths: [String] = []
    private var didPreviewCustomApp = false
    private let stackView = NSStackView()
    private let warningLabel = NSTextField(wrappingLabelWithString: "")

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
        pendingCustomAppPaths = configStore.config.customAppPaths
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

        warningLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        warningLabel.textColor = .systemOrange
        warningLabel.isHidden = true
        warningLabel.translatesAutoresizingMaskIntoConstraints = false

        stackView.orientation = .vertical
        stackView.alignment = .leading
        stackView.spacing = 6
        stackView.translatesAutoresizingMaskIntoConstraints = false

        let scroll = SettingsUI.makeScrollable(stackView, insets: NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let footer = NSStackView()
        footer.orientation = .horizontal
        footer.spacing = 8
        footer.translatesAutoresizingMaskIntoConstraints = false

        let addAppBtn = SettingsUI.button(title: "+ Add App…") { [weak self] in
            self?.addCustomApp()
        }
        let cancelBtn = SettingsUI.button(title: "Cancel") { [weak self] in
            self?.cancelClicked()
        }
        cancelBtn.keyEquivalent = "\u{1b}"
        let doneBtn = SettingsUI.button(title: "Done") { [weak self] in
            self?.doneClicked()
        }
        doneBtn.keyEquivalent = "\r"

        footer.addArrangedSubview(addAppBtn)
        footer.addArrangedSubview(NSView())
        footer.addArrangedSubview(cancelBtn)
        footer.addArrangedSubview(doneBtn)

        content.addSubview(header)
        content.addSubview(warningLabel)
        content.addSubview(scroll)
        content.addSubview(footer)

        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            warningLabel.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            warningLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            warningLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),

            scroll.topAnchor.constraint(equalTo: warningLabel.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),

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
        let displayedIndices = entries.indices.filter { catalogLookup[entries[$0].id] != nil }
        let shortcutOptions = ["—"] + (UnicodeScalar("a").value...UnicodeScalar("z").value).compactMap { UnicodeScalar($0).map(String.init) }

        for (pos, idx) in displayedIndices.enumerated() {
            let entry = entries[idx]
            guard let item = catalogLookup[entry.id] else { continue }
            let entryID = entry.id

            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false

            let check = SettingsUI.checkbox(isOn: entry.visible) { [weak self] on in
                guard let i = self?.entries.firstIndex(where: { $0.id == entryID }) else { return }
                self?.entries[i].visible = on
            }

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

            let currentKey = entry.shortcutKey?.lowercased() ?? ""
            let selectedIdx = shortcutOptions.firstIndex(of: currentKey) ?? 0
            let keyPopup = SettingsUI.popup(
                titles: shortcutOptions,
                selectedIndex: selectedIdx,
                controlSize: .small
            ) { [weak self] sel in
                guard let self, let i = self.entries.firstIndex(where: { $0.id == entryID }),
                      sel >= 0 && sel < shortcutOptions.count else { return }
                let title = shortcutOptions[sel]
                self.entries[i].shortcutKey = (title == "—") ? nil : title
                self.updateDuplicateShortcutWarning()
            }
            keyPopup.widthAnchor.constraint(equalToConstant: 56).isActive = true

            let upBtn = SettingsUI.button(title: "↑", controlSize: .small) { [weak self] in
                self?.moveEntry(id: entryID, offset: -1)
            }
            upBtn.isEnabled = pos > 0

            let downBtn = SettingsUI.button(title: "↓", controlSize: .small) { [weak self] in
                self?.moveEntry(id: entryID, offset: 1)
            }
            downBtn.isEnabled = pos < displayedIndices.count - 1

            row.addArrangedSubview(check)
            row.addArrangedSubview(iconView)
            row.addArrangedSubview(label)
            row.addArrangedSubview(keyPopup)
            row.addArrangedSubview(upBtn)
            row.addArrangedSubview(downBtn)

            stackView.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stackView.widthAnchor).isActive = true
        }

        updateDuplicateShortcutWarning()
    }

    private func moveEntry(id: String, offset: Int) {
        let catalogLookup = Dictionary(uniqueKeysWithValues: browserService.catalog.map { ($0.id, $0) })
        let displayedIndices = entries.indices.filter { catalogLookup[entries[$0].id] != nil }
        guard let pos = displayedIndices.firstIndex(where: { entries[$0].id == id }) else { return }
        let targetPos = pos + offset
        guard targetPos >= 0 && targetPos < displayedIndices.count else { return }
        entries.swapAt(displayedIndices[pos], displayedIndices[targetPos])
        rebuildRows()
    }

    private func duplicateShortcutKeys() -> [String] {
        var counts: [String: Int] = [:]
        for entry in entries {
            if let key = entry.shortcutKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !key.isEmpty {
                counts[key, default: 0] += 1
            }
        }
        return counts.filter { $0.value > 1 }.keys.sorted()
    }

    private func updateDuplicateShortcutWarning() {
        let dupes = duplicateShortcutKeys()
        if dupes.isEmpty {
            warningLabel.isHidden = true
            warningLabel.stringValue = ""
        } else {
            warningLabel.isHidden = false
            warningLabel.stringValue = "Duplicate shortcuts: \(dupes.joined(separator: ", ")). Only the first matching browser will respond."
        }
    }

    private func addCustomApp() {
        guard let win = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.beginSheetModal(for: win) { [weak self] resp in
            guard resp == .OK, let url = panel.url, let self else { return }
            if !self.pendingCustomAppPaths.contains(url.path) {
                self.pendingCustomAppPaths.append(url.path)
            }
            self.didPreviewCustomApp = true
            self.browserService.refresh(customAppPaths: self.pendingCustomAppPaths)

            // Merge only newly discovered entries so unsaved toggles, shortcuts, and ordering are preserved.
            var previewConfig = self.configStore.config
            previewConfig.customAppPaths = self.pendingCustomAppPaths
            let reconciled = self.browserService.reconciledShownBrowsers(config: previewConfig)
            let existingIDs = Set(self.entries.map(\.id))
            for newEntry in reconciled where !existingIDs.contains(newEntry.id) {
                self.entries.append(newEntry)
            }
            if let bid = Bundle(url: url)?.bundleIdentifier,
               let idx = self.entries.firstIndex(where: { $0.destination == .app(bundleID: bid) }) {
                self.entries[idx].visible = true
            }
            self.rebuildRows()
        }
    }

    private func cancelClicked() {
        if didPreviewCustomApp {
            browserService.refresh(customAppPaths: configStore.config.customAppPaths)
        }
        if let parent = window?.sheetParent, let win = window {
            parent.endSheet(win, returnCode: .cancel)
        } else {
            close()
        }
    }

    private func doneClicked() {
        configStore.update { cfg in
            cfg.customAppPaths = pendingCustomAppPaths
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
