import AppKit
import Foundation
import VaneCore

// MARK: - Picker Selection Action

public enum PickerSelectionAction {
    case open(destination: Destination, openInBackground: Bool, forceNewWindow: Bool)
    case openAndSaveDomainRule(destination: Destination, domain: String)
    case dismissed
}

// MARK: - Borderless Floating Panel Subclass

private final class FloatingPickerPanel: NSPanel {
    var onKeyDown: ((NSEvent) -> Bool)?
    var onCancel: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if let onCancel {
            onCancel()
        } else {
            orderOut(nil)
        }
    }
}

// MARK: - Metrics & Background

private enum PickerMetrics {
    static let panelPadding: CGFloat = 8
    static let tileVerticalPadding: CGFloat = 10
    /// A row wider than this switches to the list.
    static let maxRowWidth: CGFloat = 440
    static let rowSpacing: CGFloat = 4
    static let rowIconSize: CGFloat = 32
    static let listIconSize: CGFloat = 26
    static let listMinWidth: CGFloat = 228
    /// `secondaryLabelColor` is too faint for small text on glass.
    static let secondaryTextOpacity: CGFloat = 0.75
}

private enum PickerLayout {
    case row(showNames: Bool)
    case list

    init(tileCount: Int, showNames: Bool) {
        let count = CGFloat(tileCount)
        let width = count * Self.rowTileWidth(showNames: showNames)
            + (count - 1) * PickerMetrics.rowSpacing
            + 2 * PickerMetrics.panelPadding
        self = width > PickerMetrics.maxRowWidth ? .list : .row(showNames: showNames)
    }

    /// Fixed so that long names never widen the row.
    static func rowTileWidth(showNames: Bool) -> CGFloat { showNames ? 76 : 56 }

    var iconSize: CGFloat {
        switch self {
        case .row: return PickerMetrics.rowIconSize
        case .list: return PickerMetrics.listIconSize
        }
    }

    var tileRadius: CGFloat {
        switch self {
        case .row: return 16
        case .list: return 12
        }
    }

    var panelRadius: CGFloat { tileRadius + PickerMetrics.panelPadding }
}

private func makePickerBackground(containing content: NSView, cornerRadius radius: CGFloat) -> NSView {
    if #available(macOS 26.0, *) {
        let glass = NSGlassEffectView()
        glass.cornerRadius = radius
        glass.contentView = content
        return glass
    }

    let effect = NSVisualEffectView()
    effect.material = .popover
    effect.state = .active
    // Rounding the layer leaves the blur square behind the corners; only a mask image clips it.
    let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        return true
    }
    mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    mask.resizingMode = .stretch
    effect.maskImage = mask

    content.translatesAutoresizingMaskIntoConstraints = false
    effect.addSubview(content)
    NSLayoutConstraint.activate([
        content.topAnchor.constraint(equalTo: effect.topAnchor),
        content.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        content.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
        content.trailingAnchor.constraint(equalTo: effect.trailingAnchor)
    ])
    return effect
}

// MARK: - Individual Browser Tile View

private final class BrowserTileView: NSView {
    let index: Int
    let entry: ShownBrowserEntry
    let item: BrowserTargetItem
    let shortcutLabel: String
    let displayName: String

    private let layout: PickerLayout
    private let nameField: NSTextField
    private let shortcutField: NSTextField
    private var trackingAreaRef: NSTrackingArea?
    private var mouseDownInside = false

    var onSelect: ((Int, NSEvent.ModifierFlags) -> Void)?
    var onHover: ((Int) -> Void)?
    var onContextMenu: ((Int, NSView, NSEvent) -> Void)?

    var isSelected: Bool = false {
        didSet {
            needsDisplay = true
            if case .list = layout {
                let color: NSColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
                nameField.textColor = color
                shortcutField.textColor = color
            }
        }
    }

    init(
        index: Int,
        entry: ShownBrowserEntry,
        item: BrowserTargetItem,
        icon: NSImage,
        layout: PickerLayout,
        shortcutLabel: String,
        isPreview: Bool
    ) {
        self.index = index
        self.entry = entry
        self.item = item
        self.shortcutLabel = shortcutLabel
        self.displayName = item.displayName
        self.layout = layout
        self.nameField = NSTextField(labelWithString: item.displayName)
        self.shortcutField = NSTextField(labelWithString: shortcutLabel)
        super.init(frame: .zero)

        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        toolTip = displayName
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(displayName)
        let helpSuffix = isPreview
            ? "Hold Shift for private window, or Control to open in background."
            : "Hold Shift for private window, Command to always open this domain here, or Control to open in background."
        setAccessibilityHelp("Press Return or click to open link in \(displayName). \(helpSuffix)")

        layer?.cornerRadius = layout.tileRadius
        layer?.cornerCurve = .continuous

        let iconView = NSImageView(image: icon)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        nameField.lineBreakMode = .byTruncatingTail
        shortcutField.alphaValue = PickerMetrics.secondaryTextOpacity
        shortcutField.setContentCompressionResistancePriority(.required, for: .horizontal)
        shortcutField.isHidden = shortcutLabel.isEmpty

        let content = NSStackView(views: [iconView])
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)

        switch layout {
        case .row(let showNames):
            let tileWidth = PickerLayout.rowTileWidth(showNames: showNames)
            shortcutField.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            content.orientation = .vertical
            content.spacing = 6
            if showNames {
                // The icon already shows which browser it is, so spend the narrow label on what differs.
                nameField.stringValue = item.profile?.displayName ?? (item.isPrivate ? "Private" : displayName)
                nameField.font = .systemFont(ofSize: 11, weight: .medium)
                nameField.alignment = .center
                nameField.maximumNumberOfLines = 2
                nameField.lineBreakMode = .byWordWrapping
                nameField.cell?.truncatesLastVisibleLine = true
                nameField.preferredMaxLayoutWidth = tileWidth - 12
                content.addArrangedSubview(nameField)

                shortcutField.translatesAutoresizingMaskIntoConstraints = false
                addSubview(shortcutField)
                NSLayoutConstraint.activate([
                    shortcutField.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                    shortcutField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 9)
                ])
            } else {
                content.addArrangedSubview(shortcutField)
            }
            let hugsContent = content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -PickerMetrics.tileVerticalPadding)
            hugsContent.priority = .defaultHigh
            NSLayoutConstraint.activate([
                widthAnchor.constraint(equalToConstant: tileWidth),
                content.topAnchor.constraint(equalTo: topAnchor, constant: PickerMetrics.tileVerticalPadding),
                content.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -PickerMetrics.tileVerticalPadding),
                hugsContent,
                content.centerXAnchor.constraint(equalTo: centerXAnchor),
                content.widthAnchor.constraint(lessThanOrEqualToConstant: tileWidth - 12)
            ])

        case .list:
            nameField.font = .systemFont(ofSize: 13, weight: .medium)
            nameField.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
            shortcutField.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)

            content.addArrangedSubview(nameField)
            content.addArrangedSubview(shortcutField)
            content.spacing = 9
            NSLayoutConstraint.activate([
                nameField.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
                content.topAnchor.constraint(equalTo: topAnchor, constant: 6),
                content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
                content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12)
            ])
        }

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: layout.iconSize),
            iconView.heightAnchor.constraint(equalToConstant: layout.iconSize)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let highlight: NSColor
        switch layout {
        case .row: highlight = .labelColor.withAlphaComponent(0.1)
        case .list: highlight = .controlAccentColor
        }
        layer?.backgroundColor = isSelected ? highlight.cgColor : nil
        let needsOutline = isSelected && NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        layer?.borderWidth = needsOutline ? 2 : 0
        if case .list = layout {
            layer?.borderColor = NSColor.labelColor.cgColor
        } else {
            layer?.borderColor = NSColor.controlAccentColor.cgColor
        }
    }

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

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseEntered(with event: NSEvent) {
        onHover?(index)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownInside = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let wasDownInside = mouseDownInside
        mouseDownInside = false
        guard wasDownInside, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onSelect?(index, event.modifierFlags)
    }

    override func accessibilityPerformPress() -> Bool {
        onSelect?(index, [])
        return true
    }

    override func rightMouseDown(with event: NSEvent) {
        onHover?(index)
        onContextMenu?(index, self, event)
    }
}

// MARK: - Picker Panel Controller

@MainActor
public final class PickerPanelController: NSObject {
    private static let screenPadding: CGFloat = 12

    private let browserService: BrowserService
    private var panel: FloatingPickerPanel?
    private var tiles: [BrowserTileView] = []
    private var selectedIndex: Int = 0
    private var currentURL: URL?
    private var currentConfig: VaneConfig = VaneConfig()
    private var completion: ((PickerSelectionAction) -> Void)?
    private var globalClickMonitor: Any?
    private var resignObservers: [NSObjectProtocol] = []
    private var shownAtTimestamp: TimeInterval = 0
    private var isPreview: Bool = false
    private var isMenuTracking: Bool = false
    private var previousApp: NSRunningApplication?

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
        let savedPrev = previousApp
        let front = NSWorkspace.shared.frontmostApplication
        dismiss(notify: false, restoreFocus: false)

        if let front, front != NSRunningApplication.current {
            self.previousApp = front
        } else {
            self.previousApp = savedPrev
        }

        self.currentURL = url
        self.currentConfig = config
        self.completion = completion
        self.isPreview = isPreview
        self.selectedIndex = 0
        self.shownAtTimestamp = ProcessInfo.processInfo.systemUptime

        let targets = browserService.visibleTargets(config: config)

        let cursor = NSEvent.mouseLocation
        let screen = Self.screenContainingOrNearest(to: cursor)
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        // Build compact translucent panel
        let panel = FloatingPickerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 220, height: 80),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.hidesOnDeactivate = false

        let layout = PickerLayout(tileCount: targets.count, showNames: config.prompt.showBrowserNames)
        tiles = makeTiles(for: targets, layout: layout)
        let shownURL = config.prompt.showURL ? url : nil
        let content: NSView
        switch layout {
        case .row: content = makeRowContent(url: shownURL)
        case .list: content = makeListContent(url: shownURL, maxHeight: visible.height - 2 * Self.screenPadding)
        }
        tiles.first?.isSelected = true

        panel.contentView = makePickerBackground(containing: content, cornerRadius: layout.panelRadius)
        content.layoutSubtreeIfNeeded()
        if let first = tiles.first { first.scrollToVisible(first.bounds) }
        let fitting = content.fittingSize
        let panelSize = NSSize(width: ceil(fitting.width), height: ceil(fitting.height))
        let frame = positionedFrame(size: panelSize, near: cursor, on: visible)
        panel.setFrame(frame, display: true)

        panel.onKeyDown = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        panel.onCancel = { [weak self] in
            self?.dismiss(notify: true, restoreFocus: true)
        }

        self.panel = panel

        // Order onto the active Space first, then force-activate (cooperative
        // NSRunningApplication.current.activate() is ignored when another app is active
        // on macOS 14+), so both clicks and keyboard shortcuts work immediately.
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)

        installDismissMonitors(for: panel)
    }

    // MARK: - Content

    private func makeTiles(
        for targets: [(entry: ShownBrowserEntry, item: BrowserTargetItem)],
        layout: PickerLayout
    ) -> [BrowserTileView] {
        targets.enumerated().map { idx, pair in
            let keyLabel: String
            if let custom = pair.entry.shortcutKey?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                keyLabel = String(custom.prefix(1)).lowercased()
            } else if idx < 9 {
                keyLabel = "\(idx + 1)"
            } else {
                keyLabel = ""
            }

            let tile = BrowserTileView(
                index: idx,
                entry: pair.entry,
                item: pair.item,
                icon: browserService.icon(
                    for: pair.item.destination,
                    size: layout.iconSize,
                    showProfileBadge: currentConfig.prompt.showProfileBadge
                ),
                layout: layout,
                shortcutLabel: keyLabel,
                isPreview: isPreview
            )
            tile.onHover = { [weak self] hovered in
                self?.select(index: hovered, announce: false)
            }
            tile.onSelect = { [weak self] clicked, mods in
                self?.activate(index: clicked, modifiers: mods)
            }
            tile.onContextMenu = { [weak self] idx, view, event in
                self?.showTileContextMenu(index: idx, in: view, event: event)
            }
            return tile
        }
    }

    private func makeRowContent(url: URL?) -> NSView {
        let row = NSStackView(views: tiles)
        row.spacing = PickerMetrics.rowSpacing
        if let first = tiles.first {
            NSLayoutConstraint.activate(tiles.dropFirst().map { $0.heightAnchor.constraint(equalTo: first.heightAnchor) })
        }
        let stack = NSStackView(views: [row])
        stack.orientation = .vertical
        stack.spacing = 6

        if let url {
            let urlLabel = NSTextField(labelWithString: Self.compactURLDisplay(url))
            urlLabel.font = .systemFont(ofSize: 11)
            urlLabel.alphaValue = PickerMetrics.secondaryTextOpacity
            urlLabel.lineBreakMode = .byTruncatingMiddle
            urlLabel.toolTip = url.absoluteString
            urlLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            urlLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
            stack.addArrangedSubview(urlLabel)
        }
        return Self.padded(stack, bottom: url == nil ? 0 : 4)
    }

    private func makeListContent(url: URL?, maxHeight: CGFloat) -> NSView {
        let list = NSStackView(views: tiles)
        list.orientation = .vertical
        list.spacing = 2
        list.translatesAutoresizingMaskIntoConstraints = false
        var constraints = tiles.map { $0.widthAnchor.constraint(equalTo: list.widthAnchor) }
        constraints.append(list.widthAnchor.constraint(greaterThanOrEqualToConstant: PickerMetrics.listMinWidth))

        var header: NSStackView?
        if let url {
            let link = NSTextField(labelWithAttributedString: Self.attributedURLDisplay(url))
            link.alphaValue = PickerMetrics.secondaryTextOpacity
            link.lineBreakMode = .byTruncatingTail
            link.toolTip = url.absoluteString
            link.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            link.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
            header = NSStackView(views: [link])
            header?.edgeInsets = NSEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        }

        var body: NSView = list
        let listSize = list.fittingSize
        let headerHeight = header.map { $0.fittingSize.height + list.spacing } ?? 0
        let maxListHeight = maxHeight - headerHeight - 2 * PickerMetrics.panelPadding
        if listSize.height > maxListHeight {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.documentView = list
            constraints += [
                list.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
                list.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
                list.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
                scroll.widthAnchor.constraint(equalToConstant: max(listSize.width, PickerMetrics.listMinWidth)),
                scroll.heightAnchor.constraint(equalToConstant: floor(maxListHeight))
            ]
            body = scroll
        }

        let stack = NSStackView(views: [header, body].compactMap { $0 })
        stack.orientation = .vertical
        stack.spacing = list.spacing
        if let header {
            constraints.append(header.widthAnchor.constraint(equalTo: body.widthAnchor))
        }
        NSLayoutConstraint.activate(constraints)
        return Self.padded(stack)
    }

    private static func padded(_ view: NSView, bottom extraBottom: CGFloat = 0) -> NSView {
        let pad = PickerMetrics.panelPadding
        let container = NSView()
        view.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: container.topAnchor, constant: pad),
            view.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -(pad + extraBottom)),
            view.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: pad),
            view.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -pad)
        ])
        return container
    }

    public func dismiss(notify: Bool = true, restoreFocus: Bool = false) {
        removeDismissMonitors()
        panel?.orderOut(nil)
        panel = nil
        tiles.removeAll()
        isMenuTracking = false

        let appToRestore = previousApp
        previousApp = nil

        let cb = completion
        completion = nil

        if restoreFocus, let appToRestore, !appToRestore.isTerminated {
            appToRestore.activate()
        }
        if notify {
            cb?(.dismissed)
        }
    }

    private func finish(_ action: PickerSelectionAction, restoreFocus: Bool) {
        let cb = completion
        dismiss(notify: false, restoreFocus: restoreFocus)
        cb?(action)
    }

    // MARK: - Positioning (Multi-Monitor Clamped)

    private static func screenContainingOrNearest(to point: NSPoint) -> NSScreen? {
        if let exact = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
            return exact
        }
        return NSScreen.screens.min(by: { a, b in
            squaredDistance(from: point, to: a.frame) < squaredDistance(from: point, to: b.frame)
        }) ?? NSScreen.main
    }

    private static func squaredDistance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let clampedX = max(rect.minX, min(point.x, rect.maxX))
        let clampedY = max(rect.minY, min(point.y, rect.maxY))
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }

    private func positionedFrame(size: NSSize, near cursor: NSPoint, on visible: NSRect) -> NSRect {
        let clampedSize = NSSize(
            width: min(size.width, max(180, floor(visible.width - 2 * Self.screenPadding))),
            height: min(size.height, max(60, floor(visible.height - 2 * Self.screenPadding)))
        )

        let x = cursor.x - clampedSize.width / 2
        var y = cursor.y - clampedSize.height - 14

        if y < visible.minY + Self.screenPadding {
            y = cursor.y + 18
        }
        return clampedFrame(
            NSRect(origin: NSPoint(x: x, y: y), size: clampedSize),
            in: visible
        )
    }

    private func clampedFrame(_ frame: NSRect, in visible: NSRect) -> NSRect {
        let pad = Self.screenPadding
        let width = min(frame.width, max(180, floor(visible.width - 2 * pad)))
        let height = min(frame.height, max(60, floor(visible.height - 2 * pad)))
        let x = max(visible.minX + pad, min(frame.origin.x, visible.maxX - width - pad))
        let y = max(visible.minY + pad, min(frame.origin.y, visible.maxY - height - pad))
        return NSRect(x: round(x), y: round(y), width: round(width), height: round(height))
    }

    // MARK: - Selection & Keyboard Handling

    private func select(index: Int, announce: Bool = false) {
        guard !tiles.isEmpty else { return }
        let clamped = ((index % tiles.count) + tiles.count) % tiles.count
        let changed = (clamped != selectedIndex)
        selectedIndex = clamped
        for (i, tile) in tiles.enumerated() {
            tile.isSelected = (i == clamped)
        }
        tiles[clamped].scrollToVisible(tiles[clamped].bounds)
        if announce && changed && NSWorkspace.shared.isVoiceOverEnabled {
            let name = tiles[clamped].displayName
            NSAccessibility.post(
                element: NSApp as Any,
                notification: .announcementRequested,
                userInfo: [
                    .announcement: name,
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ]
            )
        }
    }

    private func activate(index: Int, modifiers: NSEvent.ModifierFlags) {
        guard index >= 0 && index < tiles.count, let url = currentURL else { return }
        let tile = tiles[index]
        var dest = tile.item.destination

        // Cmd+Click -> save domain rule and open (disabled in preview mode)
        if !isPreview, modifiers.contains(.command), let domain = url.hostWithoutWWW {
            finish(.openAndSaveDomainRule(destination: dest, domain: domain), restoreFocus: false)
            return
        }

        // Shift+Click -> open in Private Window if supported
        if modifiers.contains(.shift), let privateDest = Self.privateVariant(for: dest) {
            dest = privateDest
        }

        let inBackground = modifiers.contains(.control)
        finish(.open(destination: dest, openInBackground: inBackground, forceNewWindow: false), restoreFocus: inBackground)
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape -> cancel
        if event.keyCode == 53 {
            dismiss(notify: true, restoreFocus: true)
            return true
        }

        // Arrow keys
        if event.keyCode == 123 || event.keyCode == 126 { // Left, Up
            select(index: selectedIndex - 1, announce: true)
            return true
        }
        if event.keyCode == 124 || event.keyCode == 125 { // Right, Down
            select(index: selectedIndex + 1, announce: true)
            return true
        }

        // Ctrl+Tab / Ctrl+Shift+Tab or Tab
        if event.keyCode == 48 { // Tab
            if mods.contains(.shift) {
                select(index: selectedIndex - 1, announce: true)
            } else {
                select(index: selectedIndex + 1, announce: true)
            }
            return true
        }

        // Return (36) / Enter (76) / Space (49)
        if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 {
            activate(index: selectedIndex, modifiers: mods)
            return true
        }

        // Hardware digit keycodes (1..9 top row + numpad) so Shift+1..9 works
        // even though AppKit's charactersIgnoringModifiers still applies Shift ("!".."(").
        if let digit = Self.digitForKeyCode(event.keyCode) {
            let digitStr = "\(digit)"
            if let match = tiles.firstIndex(where: { $0.shortcutLabel == digitStr }) {
                activate(index: match, modifiers: mods)
                return true
            }
            if digit >= 1, digit <= tiles.count {
                activate(index: digit - 1, modifiers: mods)
                return true
            }
        }

        // Single-key selection: custom a-z or positional 1-9
        if let chars = event.charactersIgnoringModifiers?.lowercased(), chars.count == 1 {
            if let match = tiles.firstIndex(where: { $0.shortcutLabel == chars }) {
                activate(index: match, modifiers: mods)
                return true
            }
            if let digit = Int(chars), digit >= 1, digit <= tiles.count {
                activate(index: digit - 1, modifiers: mods)
                return true
            }
        }

        return false
    }

    // MARK: - Context Menu

    private func showTileContextMenu(index: Int, in view: NSView, event: NSEvent) {
        guard index >= 0 && index < tiles.count, let url = currentURL else { return }
        let tile = tiles[index]
        let menu = NSMenu()

        if case .browser(_, _, false) = tile.item.destination {
            if Self.privateVariant(for: tile.item.destination) != nil {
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

        if !isPreview, let domain = url.hostWithoutWWW {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let ruleItem = NSMenuItem(title: "Always Open \"\(domain)\" Here", action: #selector(contextAlwaysOpenDomain(_:)), keyEquivalent: "")
            ruleItem.target = self
            ruleItem.tag = index
            menu.addItem(ruleItem)
        }

        guard !menu.items.isEmpty else { return }
        isMenuTracking = true
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        isMenuTracking = false
    }

    @objc private func contextOpenPrivate(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count,
              let privateDest = Self.privateVariant(for: tiles[idx].item.destination) else { return }
        finish(.open(destination: privateDest, openInBackground: false, forceNewWindow: false), restoreFocus: false)
    }

    @objc private func contextOpenNewWindow(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count else { return }
        let dest = tiles[idx].item.destination
        finish(.open(destination: dest, openInBackground: false, forceNewWindow: true), restoreFocus: false)
    }

    @objc private func contextAlwaysOpenDomain(_ sender: NSMenuItem) {
        guard !isPreview else { return }
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count,
              let url = currentURL,
              let domain = url.hostWithoutWWW else { return }
        let dest = tiles[idx].item.destination
        finish(.openAndSaveDomainRule(destination: dest, domain: domain), restoreFocus: false)
    }

    // MARK: - Outside Click & Resign Dismiss

    private func installDismissMonitors(for panel: FloatingPickerPanel) {
        // Global monitor only fires for clicks delivered outside Vane's windows.
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if ProcessInfo.processInfo.systemUptime - self.shownAtTimestamp < 0.25 { return }
                self.dismiss(notify: true, restoreFocus: false)
            }
        }

        let nc = NotificationCenter.default
        let resignActive = nc.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: NSApp,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel != nil, !self.isMenuTracking else { return }
                self.dismiss(notify: true, restoreFocus: false)
            }
        }
        let resignKey = nc.addObserver(
            forName: NSWindow.didResignKeyNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.panel != nil, !self.isMenuTracking else { return }
                self.dismiss(notify: true, restoreFocus: false)
            }
        }
        resignObservers = [resignActive, resignKey]
    }

    private func removeDismissMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        let nc = NotificationCenter.default
        for token in resignObservers {
            nc.removeObserver(token)
        }
        resignObservers.removeAll()
    }

    // MARK: - Helpers

    private static func digitForKeyCode(_ keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18, 83: return 1
        case 19, 84: return 2
        case 20, 85: return 3
        case 21, 86: return 4
        case 23, 87: return 5
        case 22, 88: return 6
        case 26, 89: return 7
        case 28, 91: return 8
        case 25, 92: return 9
        default: return nil
        }
    }

    private static func privateVariant(for destination: Destination) -> Destination? {
        guard case .browser(let bundleID, let profileDir, false) = destination,
              BrowserDiscovery.spec(for: bundleID)?.privateFlag != nil else {
            return nil
        }
        return .browser(bundleID: bundleID, profileDirectory: profileDir, isPrivate: true)
    }

    private static func attributedURLDisplay(_ url: URL) -> NSAttributedString {
        let text = compactURLDisplay(url)
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor
        ])
        if let host = url.hostWithoutWWW, let range = text.range(of: host, options: [.anchored, .caseInsensitive]) {
            result.addAttribute(.font, value: NSFont.systemFont(ofSize: 12, weight: .semibold), range: NSRange(range, in: text))
        }
        return result
    }

    private static func compactURLDisplay(_ url: URL) -> String {
        if url.isFileURL { return url.path }
        var str = url.absoluteString
        if let r = str.range(of: "://") {
            str = String(str[r.upperBound...])
        }
        if str.hasPrefix("www.") { str = String(str.dropFirst(4)) }
        if str.hasSuffix("/") { str = String(str.dropLast()) }
        return str
    }
}
