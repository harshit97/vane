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
    private let browserService: BrowserService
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

    public init(
        mode: Mode,
        historyStore: HistoryStore,
        browserService: BrowserService,
        configStore: ConfigStore,
        onReopen: @escaping (URL, Destination) -> Void,
        onCreateDomainRule: @escaping (String, Destination) -> Void
    ) {
        self.mode = mode
        self.historyStore = historyStore
        self.browserService = browserService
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
        onClose?()
    }

    private func buildUI() {
        guard let content = window?.contentView else { return }

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.translatesAutoresizingMaskIntoConstraints = false

        // Top table
        let colTime = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("time"))
        colTime.title = "Time"
        colTime.width = 76
        let colURL = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("url"))
        colURL.title = "URL"
        colURL.width = 270
        let colSource = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("source"))
        colSource.title = "Source"
        colSource.width = 130
        let colDest = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("dest"))
        colDest.title = "Destination"
        colDest.width = 140
        let colTimeUs = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("us"))
        colTimeUs.title = "Latency"
        colTimeUs.width = 64

        for c in [colTime, colURL, colSource, colDest, colTimeUs] {
            tableView.addTableColumn(c)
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

        let copyBtn = NSButton(title: "Copy URL", target: self, action: #selector(copySelected))
        let reopenBtn = NSButton(title: "Reopen with Prompt", target: self, action: #selector(reopenSelected))
        let clearBtn = NSButton(title: mode == .log ? "Clear Log" : "Clear History", target: self, action: #selector(clearAll))
        let spacer = NSView()
        bar.addArrangedSubview(copyBtn)
        bar.addArrangedSubview(reopenBtn)
        bar.addArrangedSubview(spacer)
        bar.addArrangedSubview(clearBtn)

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

        DispatchQueue.main.async {
            split.setPosition(260, ofDividerAt: 0)
        }
    }

    private func updateDetail() {
        let row = tableView.selectedRow
        guard row >= 0, row < entries.count else {
            detailTextView.string = entries.isEmpty
                ? "No routed links recorded yet."
                : "Select a row to inspect routing trace, URL transforms, and latency."
            return
        }
        let e = entries[row]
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

    @objc private func copySelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < entries.count else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(entries[row].finalURL, forType: .string)
    }

    @objc private func reopenSelected() {
        let row = tableView.selectedRow
        guard row >= 0, row < entries.count, let url = URL(string: entries[row].finalURL) else { return }
        onReopen(url, .prompt)
    }

    @objc private func clearAll() {
        if mode == .log {
            historyStore.clearLogs()
        } else {
            historyStore.clearHistory()
        }
        reloadData()
    }
}
