import AppKit
import Foundation
import VaneCore

// MARK: - Picker Selection Action

public enum PickerSelectionAction {
    case open(destination: Destination, openInBackground: Bool, forceNewWindow: Bool)
    case openAndSaveDomainRule(destination: Destination, domain: String)
    case copyURL
    case dismissed
}

// MARK: - Borderless Floating Panel Subclass

private final class FloatingPickerPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?
    var onFlagsChanged: ((NSEvent) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func flagsChanged(with event: NSEvent) {
        onFlagsChanged?(event)
        super.flagsChanged(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        orderOut(nil)
    }
}

// MARK: - Individual Browser Tile View

private final class BrowserTileView: NSView {
    let index: Int
    let entry: ShownBrowserEntry
    let item: BrowserTargetItem
    let shortcutLabel: String

    private let shortcutField = NSTextField(labelWithString: "")
    private let highlightBox = NSView()
    private let iconView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?

    var onSelect: ((Int, NSEvent.ModifierFlags) -> Void)?
    var onHover: ((Int) -> Void)?
    var onContextMenu: ((Int, NSView, NSEvent) -> Void)?

    var isSelected: Bool = false {
        didSet { updateHighlight() }
    }

    init(
        index: Int,
        entry: ShownBrowserEntry,
        item: BrowserTargetItem,
        icon: NSImage,
        iconSize: CGFloat,
        showName: Bool,
        shortcutLabel: String
    ) {
        self.index = index
        self.entry = entry
        self.item = item
        self.shortcutLabel = shortcutLabel
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        toolTip = item.displayName
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(item.displayName)

        shortcutField.stringValue = shortcutLabel
        shortcutField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        shortcutField.textColor = NSColor.secondaryLabelColor
        shortcutField.alignment = .center
        shortcutField.translatesAutoresizingMaskIntoConstraints = false

        let boxPad: CGFloat = 5
        let boxSize = iconSize + boxPad * 2

        highlightBox.wantsLayer = true
        highlightBox.layer?.cornerRadius = max(10, iconSize * 0.24)
        highlightBox.layer?.masksToBounds = true
        highlightBox.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        highlightBox.addSubview(iconView)
        addSubview(shortcutField)
        addSubview(highlightBox)

        let tileWidth = max(boxSize + 4, showName ? max(boxSize + 10, 68) : boxSize + 4)

        var constraints: [NSLayoutConstraint] = [
            widthAnchor.constraint(equalToConstant: tileWidth),

            shortcutField.topAnchor.constraint(equalTo: topAnchor, constant: 2),
            shortcutField.centerXAnchor.constraint(equalTo: centerXAnchor),
            shortcutField.heightAnchor.constraint(equalToConstant: 14),

            highlightBox.topAnchor.constraint(equalTo: shortcutField.bottomAnchor, constant: 2),
            highlightBox.centerXAnchor.constraint(equalTo: centerXAnchor),
            highlightBox.widthAnchor.constraint(equalToConstant: boxSize),
            highlightBox.heightAnchor.constraint(equalToConstant: boxSize),

            iconView.centerXAnchor.constraint(equalTo: highlightBox.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: highlightBox.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize)
        ]

        if showName {
            nameField.stringValue = entry.customName?.isEmpty == false ? entry.customName! : item.displayName
            nameField.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            nameField.textColor = NSColor.labelColor
            nameField.alignment = .center
            nameField.lineBreakMode = .byTruncatingTail
            nameField.maximumNumberOfLines = 1
            nameField.translatesAutoresizingMaskIntoConstraints = false
            addSubview(nameField)
            constraints.append(contentsOf: [
                nameField.topAnchor.constraint(equalTo: highlightBox.bottomAnchor, constant: 3),
                nameField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
                nameField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
                nameField.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2)
            ])
        } else {
            constraints.append(highlightBox.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2))
        }

        NSLayoutConstraint.activate(constraints)
        updateHighlight()
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(index)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard bounds.contains(pt) else { return }
        if event.modifierFlags.contains(.control) && !event.modifierFlags.contains(.command) && !event.modifierFlags.contains(.shift) {
            // Right-click menu vs Ctrl-open in background: check standard right-click separately
            onSelect?(index, event.modifierFlags)
        } else {
            onSelect?(index, event.modifierFlags)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?(index, [])
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        onHover?(index)
        onContextMenu?(index, self, event)
    }

    private func updateHighlight() {
        if isSelected {
            highlightBox.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            shortcutField.textColor = NSColor.labelColor
        } else {
            highlightBox.layer?.backgroundColor = NSColor.clear.cgColor
            shortcutField.textColor = NSColor.secondaryLabelColor
        }
    }
}

// MARK: - Picker Panel Controller

@MainActor
public final class PickerPanelController: NSObject {
    private let browserService: BrowserService
    private var panel: FloatingPickerPanel?
    private var tiles: [BrowserTileView] = []
    private var selectedIndex: Int = 0
    private var currentURL: URL?
    private var currentConfig: VaneConfig = VaneConfig()
    private var completion: ((PickerSelectionAction) -> Void)?
    private var globalClickMonitor: Any?
    private var localKeyMonitor: Any?
    private var altActionBar: NSStackView?
    private var qrPopover: NSPopover?
    private var shownAtTimestamp: TimeInterval = 0
    private var isPreview: Bool = false

    public init(browserService: BrowserService) {
        self.browserService = browserService
        super.init()
    }

    public func show(
        url: URL,
        config: VaneConfig,
        isPreview: Bool = false,
        completion: @escaping (PickerSelectionAction) -> Void
    ) {
        dismiss(notify: false)

        self.currentURL = url
        self.currentConfig = config
        self.completion = completion
        self.isPreview = isPreview
        self.selectedIndex = 0
        self.shownAtTimestamp = ProcessInfo.processInfo.systemUptime

        let targets = browserService.visibleTargets(config: config)
        let iconSize = CGFloat(config.prompt.iconSize.iconPoints)
        let showNames = config.prompt.showBrowserNames
        let showURL = config.prompt.showURL
        let showProfileBadge = config.prompt.showProfileBadge

        // Build compact translucent panel
        let panel = FloatingPickerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 80),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let effectView = NSVisualEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 18
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.75
        effectView.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        effectView.translatesAutoresizingMaskIntoConstraints = false

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .centerX
        rootStack.spacing = 6
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        // Browser icons row + trailing More button
        let rowStack = NSStackView()
        rowStack.orientation = .horizontal
        rowStack.alignment = .centerY
        rowStack.spacing = 4
        rowStack.translatesAutoresizingMaskIntoConstraints = false

        tiles = []
        for (idx, pair) in targets.enumerated() {
            let keyLabel: String
            if let custom = pair.entry.shortcutKey?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                keyLabel = String(custom.prefix(1)).lowercased()
            } else if idx < 9 {
                keyLabel = "\(idx + 1)"
            } else {
                keyLabel = ""
            }

            let icon = browserService.icon(
                for: pair.item.destination,
                size: iconSize,
                showProfileBadge: showProfileBadge
            )
            let tile = BrowserTileView(
                index: idx,
                entry: pair.entry,
                item: pair.item,
                icon: icon,
                iconSize: iconSize,
                showName: showNames,
                shortcutLabel: keyLabel
            )
            tile.isSelected = (idx == 0)
            tile.onHover = { [weak self] hovered in
                self?.select(index: hovered)
            }
            tile.onSelect = { [weak self] clicked, mods in
                self?.activate(index: clicked, modifiers: mods)
            }
            tile.onContextMenu = { [weak self] idx, view, event in
                self?.showTileContextMenu(index: idx, in: view, event: event)
            }
            tiles.append(tile)
            rowStack.addArrangedSubview(tile)
        }

        // Trailing More (...) button
        let moreButton = NSButton()
        moreButton.bezelStyle = .regularSquare
        moreButton.isBordered = false
        moreButton.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "More")?
            .withSymbolConfiguration(.init(pointSize: max(18, iconSize * 0.50), weight: .regular))
        moreButton.contentTintColor = .secondaryLabelColor
        moreButton.target = self
        moreButton.action = #selector(moreButtonClicked(_:))
        moreButton.toolTip = "Copy, QR Code, or Share"
        moreButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            moreButton.widthAnchor.constraint(equalToConstant: max(28, iconSize * 0.72)),
            moreButton.heightAnchor.constraint(equalToConstant: max(28, iconSize * 0.72))
        ])
        rowStack.addArrangedSubview(moreButton)

        rootStack.addArrangedSubview(rowStack)

        // Optional URL preview line
        if showURL {
            let urlLabel = NSTextField(labelWithString: Self.compactURLDisplay(url))
            urlLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
            urlLabel.textColor = .secondaryLabelColor
            urlLabel.lineBreakMode = .byTruncatingMiddle
            urlLabel.maximumNumberOfLines = 1
            urlLabel.toolTip = url.absoluteString
            urlLabel.translatesAutoresizingMaskIntoConstraints = false
            urlLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            rootStack.addArrangedSubview(urlLabel)
            NSLayoutConstraint.activate([
                urlLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 360)
            ])
        }

        // Option-held quick Copy / Share bar (hidden by default)
        let altBar = NSStackView()
        altBar.orientation = .horizontal
        altBar.spacing = 8
        altBar.isHidden = true
        altBar.translatesAutoresizingMaskIntoConstraints = false

        let copyBtn = NSButton(title: "Copy URL", target: self, action: #selector(copyClicked))
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .small
        let qrBtn = NSButton(title: "QR Code", target: self, action: #selector(qrCodeClicked(_:)))
        qrBtn.bezelStyle = .rounded
        qrBtn.controlSize = .small
        altBar.addArrangedSubview(copyBtn)
        altBar.addArrangedSubview(qrBtn)
        self.altActionBar = altBar
        rootStack.addArrangedSubview(altBar)

        effectView.addSubview(rootStack)
        panel.contentView = effectView

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 8),
            rootStack.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -8),
            rootStack.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 10),
            rootStack.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -10)
        ])

        effectView.layoutSubtreeIfNeeded()
        let fitting = effectView.fittingSize
        let panelSize = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        let frame = positionedFrame(size: panelSize, near: NSEvent.mouseLocation)
        panel.setFrame(frame, display: true)

        panel.onKeyDown = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        panel.onFlagsChanged = { [weak self] event in
            self?.handleFlagsChanged(event)
        }

        self.panel = panel

        // Activate panel cleanly so keyboard shortcuts work immediately
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        installDismissMonitors()
    }

    public func dismiss(notify: Bool = true) {
        qrPopover?.close()
        qrPopover = nil
        removeDismissMonitors()
        panel?.orderOut(nil)
        panel = nil
        tiles.removeAll()
        altActionBar = nil

        let cb = completion
        completion = nil
        browserService.clearIconCache()
        if notify {
            cb?(.dismissed)
        }
    }

    // MARK: - Positioning (Multi-Monitor Clamped)

    private func positionedFrame(size: NSSize, near cursor: NSPoint) -> NSRect {
        let screen = NSScreen.screens.first(where: { NSMouseInRect(cursor, $0.frame, false) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pad: CGFloat = 12

        var x = cursor.x - size.width / 2
        var y = cursor.y - size.height - 14

        if y < visible.minY + pad {
            y = cursor.y + 18
        }
        x = max(visible.minX + pad, min(x, visible.maxX - size.width - pad))
        y = max(visible.minY + pad, min(y, visible.maxY - size.height - pad))

        return NSRect(origin: NSPoint(x: round(x), y: round(y)), size: size)
    }

    // MARK: - Selection & Keyboard Handling

    private func select(index: Int) {
        guard !tiles.isEmpty else { return }
        let clamped = ((index % tiles.count) + tiles.count) % tiles.count
        selectedIndex = clamped
        for (i, tile) in tiles.enumerated() {
            tile.isSelected = (i == clamped)
        }
    }

    private func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard index >= 0 && index < tiles.count, let url = currentURL else { return }
        let tile = tiles[index]
        var dest = tile.item.destination

        // Cmd+Click -> save domain rule and open
        if modifiers.contains(.command), let host = url.host {
            let domain = host.lowercased().hasPrefix("www.") ? String(host.lowercased().dropFirst(4)) : host.lowercased()
            let cb = completion
            dismiss(notify: false)
            cb?(.openAndSaveDomainRule(destination: dest, domain: domain))
            return
        }

        // Shift+Click -> open in Private Window if supported
        if modifiers.contains(.shift), case .browser(let bid, _, false) = dest,
           BrowserDiscovery.spec(for: bid)?.privateFlag != nil {
            dest = .browser(bundleID: bid, profileDirectory: nil, isPrivate: true)
        }

        let inBackground = modifiers.contains(.control)
        let cb = completion
        dismiss(notify: false)
        cb?(.open(destination: dest, openInBackground: inBackground, forceNewWindow: false))
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape -> cancel
        if event.keyCode == 53 {
            dismiss(notify: true)
            return true
        }

        // Cmd+C -> copy URL
        if mods.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
            copyClicked()
            return true
        }

        // Left / Right arrow keys
        if event.keyCode == 123 { // Left
            select(index: selectedIndex - 1)
            return true
        }
        if event.keyCode == 124 { // Right
            select(index: selectedIndex + 1)
            return true
        }

        // Ctrl+Tab / Ctrl+Shift+Tab or Tab
        if event.keyCode == 48 { // Tab
            if mods.contains(.shift) {
                select(index: selectedIndex - 1)
            } else {
                select(index: selectedIndex + 1)
            }
            return true
        }

        // Return (36) / Enter (76) / Space (49)
        if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 {
            activate(index: selectedIndex, modifiers: mods)
            return true
        }

        // Single-key selection: custom a-z or positional 1-9
        if let chars = event.charactersIgnoringModifiers?.lowercased(), chars.count == 1 {
            // Check custom shortcuts first
            if let match = tiles.firstIndex(where: { $0.shortcutLabel == chars }) {
                activate(index: match, modifiers: mods)
                return true
            }
            // Fallback numeric 1-9 by position
            if let digit = Int(chars), digit >= 1, digit <= tiles.count {
                activate(index: digit - 1, modifiers: mods)
                return true
            }
        }

        return false
    }

    private func handleFlagsChanged(_ event: NSEvent) {
        let optHeld = event.modifierFlags.contains(.option)
        if let bar = altActionBar, bar.isHidden == optHeld {
            bar.isHidden = !optHeld
            if let panel, let content = panel.contentView {
                content.layoutSubtreeIfNeeded()
                let fitting = content.fittingSize
                var f = panel.frame
                let deltaH = ceil(fitting.height) - f.height
                f.size.height = ceil(fitting.height)
                f.origin.y -= deltaH
                f.size.width = max(f.width, ceil(fitting.width))
                panel.setFrame(f, display: true)
            }
        }
    }

    // MARK: - Context Menu & More Menu

    private func showTileContextMenu(index: Int, in view: NSView, event: NSEvent) {
        guard index >= 0 && index < tiles.count, let url = currentURL else { return }
        let tile = tiles[index]
        let menu = NSMenu()

        if case .browser(let bid, _, false) = tile.item.destination {
            if BrowserDiscovery.spec(for: bid)?.privateFlag != nil {
                let privItem = NSMenuItem(title: "Open in Private Window", action: #selector(contextOpenPrivate(_:)), keyEquivalent: "")
                privItem.target = self
                privItem.tag = index
                menu.addItem(privItem)
            }
            let newWinItem = NSMenuItem(title: "Open in New Window", action: #selector(contextOpenNewWindow(_:)), keyEquivalent: "")
            newWinItem.target = self
            newWinItem.tag = index
            menu.addItem(newWinItem)
        }

        if let host = url.host {
            let domain = host.lowercased().hasPrefix("www.") ? String(host.lowercased().dropFirst(4)) : host.lowercased()
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let ruleItem = NSMenuItem(title: "Always Open \"\(domain)\" Here", action: #selector(contextAlwaysOpenDomain(_:)), keyEquivalent: "")
            ruleItem.target = self
            ruleItem.tag = index
            menu.addItem(ruleItem)
        }

        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    @objc private func contextOpenPrivate(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count,
              case .browser(let bid, _, _) = tiles[idx].item.destination else { return }
        let cb = completion
        dismiss(notify: false)
        cb?(.open(destination: .browser(bundleID: bid, profileDirectory: nil, isPrivate: true), openInBackground: false, forceNewWindow: false))
    }

    @objc private func contextOpenNewWindow(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count else { return }
        let dest = tiles[idx].item.destination
        let cb = completion
        dismiss(notify: false)
        cb?(.open(destination: dest, openInBackground: false, forceNewWindow: true))
    }

    @objc private func contextAlwaysOpenDomain(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count, let host = currentURL?.host else { return }
        let domain = host.lowercased().hasPrefix("www.") ? String(host.lowercased().dropFirst(4)) : host.lowercased()
        let dest = tiles[idx].item.destination
        let cb = completion
        dismiss(notify: false)
        cb?(.openAndSaveDomainRule(destination: dest, domain: domain))
    }

    @objc private func moreButtonClicked(_ sender: NSButton) {
        guard let url = currentURL else { return }
        let menu = NSMenu()

        let copyItem = NSMenuItem(title: "Copy", action: #selector(copyClicked), keyEquivalent: "c")
        copyItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyItem.target = self
        menu.addItem(copyItem)

        let qrItem = NSMenuItem(title: "QR Code", action: #selector(qrCodeClicked(_:)), keyEquivalent: "")
        qrItem.image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil)
        qrItem.target = self
        qrItem.representedObject = sender
        menu.addItem(qrItem)

        menu.addItem(.separator())

        let sharePicker = NSSharingServicePicker(items: [url])
        let shareRoot = sharePicker.standardShareMenuItem
        shareRoot.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        menu.addItem(shareRoot)

        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    @objc private func copyClicked() {
        let cb = completion
        dismiss(notify: false)
        cb?(.copyURL)
    }

    @objc private func qrCodeClicked(_ sender: Any?) {
        guard let url = currentURL, let panel, let anchor = panel.contentView else { return }
        guard let qrImg = Self.generateQRCode(for: url.absoluteString, size: 180) else { return }

        let vc = NSViewController()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 204, height: 224))
        let iv = NSImageView(frame: NSRect(x: 12, y: 32, width: 180, height: 180))
        iv.image = qrImg
        iv.imageScaling = .scaleProportionallyUpOrDown
        container.addSubview(iv)

        let caption = NSTextField(labelWithString: url.host ?? url.absoluteString)
        caption.frame = NSRect(x: 12, y: 8, width: 180, height: 18)
        caption.alignment = .center
        caption.font = NSFont.systemFont(ofSize: 11)
        caption.textColor = .secondaryLabelColor
        caption.lineBreakMode = .byTruncatingMiddle
        container.addSubview(caption)

        vc.view = container
        let pop = NSPopover()
        pop.contentViewController = vc
        pop.behavior = .transient
        pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        self.qrPopover = pop
    }

    @objc private func performShareService(_ sender: NSMenuItem) {
        guard let service = sender.representedObject as? NSSharingService,
              let url = currentURL else { return }
        dismiss(notify: true)
        service.perform(withItems: [url])
    }

    // MARK: - Outside Click Dismiss

    private func installDismissMonitors() {
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // Ignore spurious clicks within first 250ms of appearing
                if ProcessInfo.processInfo.systemUptime - self.shownAtTimestamp < 0.25 { return }
                if self.qrPopover?.isShown == true { return }
                self.dismiss(notify: true)
            }
        }
    }

    private func removeDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localKeyMonitor {
            NSEvent.removeMonitor(m)
            localKeyMonitor = nil
        }
    }

    // MARK: - Helpers

    private static func compactURLDisplay(_ url: URL) -> String {
        var str = url.absoluteString
        if let r = str.range(of: "://") {
            str = String(str[r.upperBound...])
        }
        if str.hasPrefix("www.") { str = String(str.dropFirst(4)) }
        if str.hasSuffix("/") { str = String(str.dropLast()) }
        return str
    }

    /// Pure-Swift QR code renderer (zero CoreImage / NSCIImageRep linkage).
    private static func generateQRCode(for string: String, size: CGFloat) -> NSImage? {
        guard let matrix = QRCodeGenerator.generate(string, errorCorrection: .medium, quietZone: 4) else {
            return nil
        }
        let modulesCount = matrix.totalSize
        let scale = max(1, Int(floor(max(size, CGFloat(modulesCount)) * 2.0 / CGFloat(modulesCount))))
        let pixelSize = modulesCount * scale

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: pixelSize,
            height: pixelSize,
            bitsPerComponent: 8,
            bytesPerRow: pixelSize,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }

        ctx.setAllowsAntialiasing(false)
        ctx.setShouldAntialias(false)
        ctx.interpolationQuality = .none

        // Fill white background (includes quiet zone)
        ctx.setFillColor(gray: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: pixelSize, height: pixelSize))

        // Draw crisp dark modules (flip Y so row 0 is at the top)
        ctx.setFillColor(gray: 0.0, alpha: 1.0)
        for row in 0..<matrix.size {
            let y = (modulesCount - 1 - (row + matrix.quietZone)) * scale
            for col in 0..<matrix.size where matrix[row, col] {
                let x = (col + matrix.quietZone) * scale
                ctx.fill(CGRect(x: x, y: y, width: scale, height: scale))
            }
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}
