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
    var onCancel: (() -> Void)?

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
        if let onCancel {
            onCancel()
        } else {
            orderOut(nil)
        }
    }
}

// MARK: - Appearance-Aware Effect View

private final class PickerEffectView: NSVisualEffectView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorderColor()
    }

    override func updateLayer() {
        super.updateLayer()
        updateBorderColor()
    }

    func updateBorderColor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.35).cgColor
        }
    }
}

// MARK: - Individual Browser Tile View

private final class BrowserTileView: NSView {
    let index: Int
    let entry: ShownBrowserEntry
    let item: BrowserTargetItem
    let shortcutLabel: String
    let displayName: String

    private let shortcutField = NSTextField(labelWithString: "")
    private let highlightBox = NSBox()
    private let iconView = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private var trackingAreaRef: NSTrackingArea?
    private var mouseDownInside = false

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
        shortcutLabel: String,
        isPreview: Bool
    ) {
        self.index = index
        self.entry = entry
        self.item = item
        self.shortcutLabel = shortcutLabel
        self.displayName = entry.customName?.isEmpty == false ? entry.customName! : item.displayName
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

        shortcutField.stringValue = shortcutLabel
        shortcutField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        shortcutField.textColor = .secondaryLabelColor
        shortcutField.alignment = .center
        shortcutField.translatesAutoresizingMaskIntoConstraints = false

        let boxPad: CGFloat = 5
        let boxSize = iconSize + boxPad * 2

        highlightBox.boxType = .custom
        highlightBox.borderWidth = 1
        highlightBox.borderColor = .clear
        highlightBox.cornerRadius = max(12, iconSize * 0.28)
        highlightBox.contentViewMargins = .zero
        highlightBox.fillColor = .clear
        highlightBox.wantsLayer = true
        highlightBox.layer?.cornerCurve = .continuous
        highlightBox.translatesAutoresizingMaskIntoConstraints = false

        iconView.image = icon
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let boxContent = highlightBox.contentView ?? highlightBox
        boxContent.addSubview(iconView)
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

            iconView.centerXAnchor.constraint(equalTo: boxContent.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: boxContent.centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: iconSize),
            iconView.heightAnchor.constraint(equalToConstant: iconSize)
        ]

        if showName {
            nameField.stringValue = displayName
            nameField.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
            nameField.textColor = .labelColor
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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateHighlight()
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

    private func updateHighlight() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if isSelected {
                highlightBox.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
                highlightBox.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.48)
                shortcutField.textColor = .labelColor
            } else {
                highlightBox.fillColor = .clear
                highlightBox.borderColor = .clear
                shortcutField.textColor = .secondaryLabelColor
            }
        }
    }
}

// MARK: - Picker Panel Controller

@MainActor
public final class PickerPanelController: NSObject {
    private static let screenPadding: CGFloat = 12
    private static let horizontalContentPadding: CGFloat = 20

    private let browserService: BrowserService
    private var panel: FloatingPickerPanel?
    private var tiles: [BrowserTileView] = []
    private var selectedIndex: Int = 0
    private var currentURL: URL?
    private var currentConfig: VaneConfig = VaneConfig()
    private var completion: ((PickerSelectionAction) -> Void)?
    private var globalClickMonitor: Any?
    private var resignObservers: [NSObjectProtocol] = []
    private var altActionBar: NSStackView?
    private var qrPopover: NSPopover?
    private var activeSharePicker: NSSharingServicePicker?
    private var shownAtTimestamp: TimeInterval = 0
    private var isPreview: Bool = false
    private var isMenuTracking: Bool = false
    private var previousApp: NSRunningApplication?
    private var maxPanelWidth: CGFloat = 1400
    private var basePanelSize: NSSize = .zero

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
        let iconSize = CGFloat(config.prompt.iconSize.iconPoints)
        let showNames = config.prompt.showBrowserNames
        let showURL = config.prompt.showURL
        let showProfileBadge = config.prompt.showProfileBadge

        let cursor = NSEvent.mouseLocation
        let screen = Self.screenContainingOrNearest(to: cursor)
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        maxPanelWidth = max(180, floor(visible.width - 2 * Self.screenPadding))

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

        let effectView = PickerEffectView()
        effectView.material = .popover
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 18
        effectView.layer?.cornerCurve = .continuous
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 0.75
        effectView.updateBorderColor()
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
                shortcutLabel: keyLabel,
                isPreview: isPreview
            )
            tile.isSelected = (idx == 0)
            tile.onHover = { [weak self] hovered in
                self?.select(index: hovered, announce: false)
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

        // Trailing More (...) button optically aligned with the browser icon centerline
        let moreButton = NSButton()
        moreButton.bezelStyle = .regularSquare
        moreButton.isBordered = false
        moreButton.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: "More")?
            .withSymbolConfiguration(.init(pointSize: max(14, iconSize * 0.34), weight: .semibold))
        moreButton.contentTintColor = .secondaryLabelColor
        moreButton.target = self
        moreButton.action = #selector(moreButtonClicked(_:))
        moreButton.toolTip = "Copy, QR Code, or Share"
        moreButton.translatesAutoresizingMaskIntoConstraints = false

        let boxSize = iconSize + 10
        let moreContainer = NSView()
        moreContainer.translatesAutoresizingMaskIntoConstraints = false
        moreContainer.addSubview(moreButton)
        let moreWidth = max(26, iconSize * 0.62)
        let bottomOffset: CGFloat = showNames ? 18 : 2
        NSLayoutConstraint.activate([
            moreContainer.widthAnchor.constraint(equalToConstant: moreWidth),
            moreButton.topAnchor.constraint(equalTo: moreContainer.topAnchor, constant: 18),
            moreButton.bottomAnchor.constraint(equalTo: moreContainer.bottomAnchor, constant: -bottomOffset),
            moreButton.centerXAnchor.constraint(equalTo: moreContainer.centerXAnchor),
            moreButton.widthAnchor.constraint(equalToConstant: moreWidth),
            moreButton.heightAnchor.constraint(equalToConstant: boxSize)
        ])
        rowStack.addArrangedSubview(moreContainer)

        // Wrap row in a horizontal scroll view only if it would exceed the screen width.
        rowStack.layoutSubtreeIfNeeded()
        let naturalRowWidth = ceil(rowStack.fittingSize.width)
        let maxRowWidth = max(140, maxPanelWidth - Self.horizontalContentPadding)
        if naturalRowWidth > maxRowWidth {
            let rowScroll = NSScrollView()
            rowScroll.documentView = rowStack
            rowScroll.drawsBackground = false
            rowScroll.hasHorizontalScroller = true
            rowScroll.hasVerticalScroller = false
            rowScroll.autohidesScrollers = true
            rowScroll.translatesAutoresizingMaskIntoConstraints = false
            let rowHeight = ceil(rowStack.fittingSize.height)
            NSLayoutConstraint.activate([
                rowStack.topAnchor.constraint(equalTo: rowScroll.contentView.topAnchor),
                rowStack.leadingAnchor.constraint(equalTo: rowScroll.contentView.leadingAnchor),
                rowStack.heightAnchor.constraint(equalToConstant: rowHeight),
                rowStack.widthAnchor.constraint(equalToConstant: naturalRowWidth),
                rowScroll.widthAnchor.constraint(equalToConstant: maxRowWidth),
                rowScroll.heightAnchor.constraint(equalToConstant: rowHeight + 4)
            ])
            rootStack.addArrangedSubview(rowScroll)
        } else {
            rootStack.addArrangedSubview(rowStack)
        }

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
                urlLabel.widthAnchor.constraint(lessThanOrEqualToConstant: min(360, maxRowWidth))
            ])
        }

        // Option-held quick Copy / QR bar (hidden by default)
        let altBar = NSStackView()
        altBar.orientation = .horizontal
        altBar.spacing = 8
        altBar.isHidden = true
        altBar.translatesAutoresizingMaskIntoConstraints = false

        let copyBtn = NSButton(title: "Copy URL", target: self, action: #selector(copyClicked))
        copyBtn.bezelStyle = .rounded
        copyBtn.controlSize = .small
        let qrBtn = NSButton(title: "QR Code", target: self, action: #selector(qrCodeClicked))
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
        let panelSize = NSSize(width: min(ceil(fitting.width), maxPanelWidth), height: ceil(fitting.height))
        self.basePanelSize = panelSize
        let frame = positionedFrame(size: panelSize, near: cursor, on: visible)
        panel.setFrame(frame, display: true)

        panel.onKeyDown = { [weak self] event in
            self?.handleKeyDown(event) ?? false
        }
        panel.onFlagsChanged = { [weak self] event in
            self?.handleFlagsChanged(event)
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

    public func dismiss(notify: Bool = true, restoreFocus: Bool = false) {
        qrPopover?.close()
        qrPopover = nil
        activeSharePicker = nil
        removeDismissMonitors()
        panel?.orderOut(nil)
        panel = nil
        tiles.removeAll()
        altActionBar = nil
        isMenuTracking = false
        basePanelSize = .zero

        let appToRestore = previousApp
        previousApp = nil

        let cb = completion
        completion = nil
        browserService.clearIconCache()

        if restoreFocus, let appToRestore, !appToRestore.isTerminated {
            appToRestore.activate()
        }
        if notify {
            cb?(.dismissed)
        }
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
        if !isPreview, modifiers.contains(.command), let domain = Self.normalizedDomain(from: url) {
            let cb = completion
            dismiss(notify: false, restoreFocus: false)
            cb?(.openAndSaveDomainRule(destination: dest, domain: domain))
            return
        }

        // Shift+Click -> open in Private Window if supported
        if modifiers.contains(.shift), let privateDest = Self.privateVariant(for: dest) {
            dest = privateDest
        }

        let inBackground = modifiers.contains(.control)
        let cb = completion
        dismiss(notify: false, restoreFocus: inBackground)
        cb?(.open(destination: dest, openInBackground: inBackground, forceNewWindow: false))
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Escape -> cancel
        if event.keyCode == 53 {
            dismiss(notify: true, restoreFocus: true)
            return true
        }

        // Cmd+C -> copy URL
        if mods.contains(.command), event.charactersIgnoringModifiers?.lowercased() == "c" {
            copyClicked()
            return true
        }

        // Left / Right arrow keys
        if event.keyCode == 123 { // Left
            select(index: selectedIndex - 1, announce: true)
            return true
        }
        if event.keyCode == 124 { // Right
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

    private func handleFlagsChanged(_ event: NSEvent) {
        let optHeld = event.modifierFlags.contains(.option)
        guard let bar = altActionBar, bar.isHidden == optHeld else { return }
        bar.isHidden = !optHeld
        guard let panel, let content = panel.contentView else { return }

        content.layoutSubtreeIfNeeded()
        let fitting = content.fittingSize
        let currentFrame = panel.frame
        let center = NSPoint(x: currentFrame.midX, y: currentFrame.midY)
        let visible = Self.screenContainingOrNearest(to: center)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxWidth = max(180, floor(visible.width - 2 * Self.screenPadding))

        let newSize: NSSize
        if optHeld {
            newSize = NSSize(
                width: min(ceil(fitting.width), maxWidth),
                height: ceil(fitting.height)
            )
        } else {
            newSize = NSSize(
                width: min(max(basePanelSize.width, ceil(fitting.width)), maxWidth),
                height: ceil(fitting.height)
            )
        }

        let desiredFrame = NSRect(
            x: currentFrame.midX - newSize.width / 2,
            y: currentFrame.maxY - newSize.height,
            width: newSize.width,
            height: newSize.height
        )
        panel.setFrame(clampedFrame(desiredFrame, in: visible), display: true)
        panel.invalidateShadow()
    }

    // MARK: - Context Menu & More Menu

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

        if !isPreview, let domain = Self.normalizedDomain(from: url) {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            let ruleItem = NSMenuItem(title: "Always Open \"\(domain)\" Here", action: #selector(contextAlwaysOpenDomain(_:)), keyEquivalent: "")
            ruleItem.target = self
            ruleItem.tag = index
            menu.addItem(ruleItem)
        }

        isMenuTracking = true
        NSMenu.popUpContextMenu(menu, with: event, for: view)
        isMenuTracking = false
    }

    @objc private func contextOpenPrivate(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count,
              let privateDest = Self.privateVariant(for: tiles[idx].item.destination) else { return }
        let cb = completion
        dismiss(notify: false, restoreFocus: false)
        cb?(.open(destination: privateDest, openInBackground: false, forceNewWindow: false))
    }

    @objc private func contextOpenNewWindow(_ sender: NSMenuItem) {
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count else { return }
        let dest = tiles[idx].item.destination
        let cb = completion
        dismiss(notify: false, restoreFocus: false)
        cb?(.open(destination: dest, openInBackground: false, forceNewWindow: true))
    }

    @objc private func contextAlwaysOpenDomain(_ sender: NSMenuItem) {
        guard !isPreview else { return }
        let idx = sender.tag
        guard idx >= 0 && idx < tiles.count,
              let url = currentURL,
              let domain = Self.normalizedDomain(from: url) else { return }
        let dest = tiles[idx].item.destination
        let cb = completion
        dismiss(notify: false, restoreFocus: false)
        cb?(.openAndSaveDomainRule(destination: dest, domain: domain))
    }

    @objc private func moreButtonClicked(_ sender: NSButton) {
        guard let url = currentURL else { return }
        let menu = NSMenu()

        let copyItem = NSMenuItem(title: "Copy", action: #selector(copyClicked), keyEquivalent: "c")
        copyItem.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        copyItem.target = self
        menu.addItem(copyItem)

        let qrItem = NSMenuItem(title: "QR Code", action: #selector(qrCodeClicked), keyEquivalent: "")
        qrItem.image = NSImage(systemSymbolName: "qrcode", accessibilityDescription: nil)
        qrItem.target = self
        menu.addItem(qrItem)

        menu.addItem(.separator())

        let sharePicker = NSSharingServicePicker(items: [url])
        self.activeSharePicker = sharePicker
        let shareRoot = sharePicker.standardShareMenuItem
        shareRoot.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: nil)
        menu.addItem(shareRoot)

        isMenuTracking = true
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        isMenuTracking = false
    }

    @objc private func copyClicked() {
        let cb = completion
        dismiss(notify: false, restoreFocus: true)
        cb?(.copyURL)
    }

    @objc private func qrCodeClicked() {
        guard let url = currentURL, let panel, let anchor = panel.contentView else { return }
        guard let qrImg = Self.generateQRCode(for: url.absoluteString, size: 180) else {
            NSSound.beep()
            let vc = NSViewController()
            let container = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 52))
            let msg = NSTextField(wrappingLabelWithString: "URL is too long to encode as a QR code.")
            msg.frame = NSRect(x: 12, y: 12, width: 196, height: 28)
            msg.alignment = .center
            msg.font = NSFont.systemFont(ofSize: 11.5)
            msg.textColor = .secondaryLabelColor
            container.addSubview(msg)
            vc.view = container
            let pop = NSPopover()
            pop.contentViewController = vc
            pop.behavior = .transient
            pop.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            self.qrPopover = pop
            return
        }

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

    // MARK: - Outside Click & Resign Dismiss

    private func installDismissMonitors(for panel: FloatingPickerPanel) {
        // Global monitor only fires for clicks delivered outside Vane's windows (picker + QR popover).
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
                if self.qrPopover?.isShown == true { return }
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

    private static func normalizedDomain(from url: URL) -> String? {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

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
        guard let matrix = QRCodeGenerator.generate(string, errorCorrection: .medium, quietZone: 4)
            ?? QRCodeGenerator.generate(string, errorCorrection: .low, quietZone: 4) else {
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
