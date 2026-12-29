import AppKit
import Foundation
import VaneCore

@MainActor
public final class LogAndHistoryWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    public enum Mode {
        case log
        case history
    }

    private let mode: Mode
    private let historyStore: HistoryStore
    private let configStore: ConfigStore
    private let onReopen: (URL, Destination) -> Void
    private let onCreateDomainRule: (String, Destination) -> Void
    public var onClose: (() -> Void)?

    private static let dateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.timeStyle = .medium
        fmt.dateStyle = .none
        return fmt
    }()

    private var entries: [RoutingLogEntry] = []
    private let tableView = NSTableView()
    private let detailTextView = NSTextView()
    private var copyBtn: NSButton?
    private var reopenBtn: NSButton?
    private var createRuleBtn: NSButton?

    public init(
        mode: Mode,
        historyStore: HistoryStore,
        configStore: ConfigStore,
        onReopen: @escaping (URL, Destination) -> Void,
        onCreateDomainRule: @escaping (String, Destination) -> Void
    ) {
        self.mode = mode
        self.historyStore = historyStore
        self.configStore = configStore
        self.onReopen = onReopen
        self.onCreateDomainRule = onCreateDomainRule

        let title = mode == .log ? "Vane — Routing Log" : "Vane — Link History (Last 100)"
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 440),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.center()
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildUI()
        reloadData()
    }

    required init?(coder: NSCoder) { nil }

    public func reloadData() {
        entries = mode == .log ? historyStore.recentLogs() : historyStore.historyEntries()
        tableView.reloadData()
        updateDetail()
    }

    public func windowWillClose(_ notification: Notification) {
        entries = []
        tableView.dataSource = nil
        tableView.delegate = nil
        window?.delegate = nil
        onClose?()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false

        // Top table
        let columns: [(id: String, title: String, width: CGFloat)] = [
            ("time", "Time", 76),
            ("url", "URL", 270),
            ("source", "Source", 130),
            ("dest", "Destination", 140),
            ("us", "Latency", 64)
        ]
        for spec in columns {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(spec.id))
            col.title = spec.title
            col.width = spec.width
            tableView.addTableColumn(col)
        }
        tableView.dataSource = self
        tableView.delegate = self
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.rowHeight = 22

        let tableScroll = NSScrollView()
        tableScroll.documentView = tableView
        tableScroll.hasVerticalScroller = true
        tableScroll.borderType = .bezelBorder

        // Bottom trace detail
        detailTextView.isEditable = false
        detailTextView.font = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
        detailTextView.backgroundColor = .textBackgroundColor
        detailTextView.textContainerInset = NSSize(width: 8, height: 8)
        let detailScroll = NSScrollView()
        detailScroll.documentView = detailTextView
        detailScroll.hasVerticalScroller = true
        detailScroll.borderType = .bezelBorder

        split.addArrangedSubview(tableScroll)
        split.addArrangedSubview(detailScroll)

        // Bottom toolbar
        let bar = NSStackView()
        bar.orientation = .horizontal
        bar.spacing = 8
        bar.translatesAutoresizingMaskIntoConstraints = false

        let copy = SettingsUI.button(title: "Copy URL") { [weak self] in self?.copySelected() }
        let reopen = SettingsUI.button(title: "Reopen with Prompt") { [weak self] in self?.reopenSelected() }
        let createRule = SettingsUI.button(title: "Rule for Domain") { [weak self] in self?.createRuleForSelected() }
        let clear = SettingsUI.button(title: mode == .log ? "Clear Log" : "Clear History") { [weak self] in self?.clearAll() }
        self.copyBtn = copy
        self.reopenBtn = reopen
        self.createRuleBtn = createRule

        bar.addArrangedSubview(copy)
        bar.addArrangedSubview(reopen)
        bar.addArrangedSubview(createRule)
        bar.addArrangedSubview(NSView())
        bar.addArrangedSubview(clear)

        content.addSubview(split)
        content.addSubview(bar)

        NSLayoutConstraint.activate([
            split.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            split.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),

            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10)
        ])

        // Lay out synchronously so the divider opens at the right height with zero first-frame flash.
        content.layoutSubtreeIfNeeded()
        split.adjustSubviews()
        split.setPosition(260, ofDividerAt: 0)
    }

    private func selectedEntry() -> RoutingLogEntry? {
        let row = tableView.selectedRow
        guard row >= 0, row < entries.count else { return nil }
        return entries[row]
    }

    private func updateDetail() {
        guard let e = selectedEntry() else {
            copyBtn?.isEnabled = false
            reopenBtn?.isEnabled = false
            createRuleBtn?.isEnabled = false
            detailTextView.string = entries.isEmpty
                ? "No routed links recorded yet."
                : "Select a row to inspect routing trace, URL transforms, and latency."
            return
        }

        let url = URL(string: e.finalURL)
        let dest = Self.parseDestination(idKey: e.destinationKey)
        copyBtn?.isEnabled = (url != nil)
        reopenBtn?.isEnabled = (url != nil)
        createRuleBtn?.isEnabled = (url?.host?.isEmpty == false && dest != nil && dest != .prompt)

        var lines: [String] = [
            "Original URL : \(e.originalURL)",
            "Final URL    : \(e.finalURL)",
            "Source App   : \(e.sourceAppBundleID ?? "(unknown)")",
            "Matched Rule : \(e.matchedRuleName ?? "(Primary fallback)")",
            "Destination  : \(e.destinationDisplayName) [\(e.destinationKey)]",
            "Latency      : \(e.elapsedMicroseconds) µs",
            "",
            "Trace:"
        ]
        for step in e.trace {
            lines.append("  • \(step)")
        }
        detailTextView.string = lines.joined(separator: "\n")
    }

    // MARK: - NSTableViewDataSource / Delegate

    public func numberOfRows(in tableView: NSTableView) -> Int {
        entries.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < entries.count, let id = tableColumn?.identifier.rawValue else { return nil }
        let e = entries[row]
        let text: String
        switch id {
        case "time":
            text = Self.dateFormatter.string(from: e.timestamp)
        case "url":
            text = e.finalURL
        case "source":
            text = e.sourceAppBundleID ?? "—"
        case "dest":
            text = e.destinationDisplayName
        case "us":
            text = "\(e.elapsedMicroseconds) µs"
        default:
            text = ""
        }

        let cellID = NSUserInterfaceItemIdentifier("cell-\(id)")
        let tf = (tableView.makeView(withIdentifier: cellID, owner: nil) as? NSTextField) ?? {
            let label = NSTextField(labelWithString: "")
            label.identifier = cellID
            label.lineBreakMode = .byTruncatingTail
            label.font = NSFont.systemFont(ofSize: 11.5)
            return label
        }()
        tf.stringValue = text
        return tf
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        updateDetail()
    }

    // MARK: - Actions

    private func copySelected() {
        guard let e = selectedEntry() else { return }
        let formatted: String
        if let url = URL(string: e.finalURL) {
            formatted = BrowserLauncher.formattedCopyString(for: url, extras: configStore.config.extras)
        } else {
            formatted = e.finalURL
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(formatted, forType: .string)
    }

    private func reopenSelected() {
        guard let e = selectedEntry(), let url = URL(string: e.finalURL) else { return }
        onReopen(url, .prompt)
    }

    private func createRuleForSelected() {
        guard let e = selectedEntry(),
              let host = URL(string: e.finalURL)?.host?.lowercased(),
              !host.isEmpty,
              let dest = Self.parseDestination(idKey: e.destinationKey),
              dest != .prompt else { return }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        onCreateDomainRule(domain, dest)
    }

    private static func parseDestination(idKey: String) -> Destination? {
        if idKey == "prompt" { return .prompt }
        if idKey == "copyURL" { return .copyURL }
        if idKey.hasPrefix("shortcut:") {
            return .shortcut(name: String(idKey.dropFirst("shortcut:".count)))
        }
        if idKey.hasPrefix("app:") {
            return .app(bundleID: String(idKey.dropFirst("app:".count)))
        }
        if idKey.hasPrefix("browser:") {
            let parts = idKey.dropFirst("browser:".count).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2 else { return nil }
            let bundleID = parts[0]
            let decodedProfile = parts[1]
                .replacingOccurrences(of: "%3A", with: ":")
                .replacingOccurrences(of: "%25", with: "%")
            let isPrivate = parts.count >= 3 && parts[2] == "private"
            return .browser(
                bundleID: bundleID,
                profileDirectory: decodedProfile.isEmpty ? nil : decodedProfile,
                isPrivate: isPrivate
            )
        }
        return nil
    }

    private func clearAll() {
        if mode == .log {
            historyStore.clearLogs()
        } else {
            historyStore.clearHistory()
        }
        reloadData()
    }
}
