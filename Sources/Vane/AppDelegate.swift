import AppKit
import Foundation
import VaneCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public let configStore = ConfigStore()
    public let browserService = BrowserService()
    public private(set) lazy var launcher = BrowserLauncher(browserService: browserService)
    public private(set) lazy var pickerController = PickerPanelController(browserService: browserService)
    public private(set) lazy var menuBarController = MenuBarController(configStore: configStore, browserService: browserService)
    public private(set) lazy var hotkeyManager = GlobalHotkeyManager()
    private let routingLog = RoutingLog()

    // Strictly on-demand window controllers — deallocated immediately on windowWillClose to keep RSS < 15 MB.
    private var settingsController: SettingsWindowController?
    private var logController: RoutingLogWindowController?

    private var isScreenLocked: Bool = false
    private var hasFinishedLaunching: Bool = false
    private var pendingLinks: [PendingLink] = []
    private var promptQueue: [PendingPromptRequest] = []
    private var isShowingPrompt: Bool = false
    private lazy var lastAppliedConfig: VaneConfig = configStore.config
    private lazy var linkDetector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private struct PendingLink {
        let url: URL
        let sourceBundleID: String?
        let isFn: Bool
    }

    private struct PendingPromptRequest {
        let url: URL
        let config: VaneConfig
        /// Nil when previewing the prompt.
        let decision: RouteDecision?
        let sourceAppBundleID: String?
        let openInBackground: Bool
    }

    // MARK: - Application Lifecycle

    public func applicationWillFinishLaunching(_ notification: Notification) {
        // Register Apple Event handler early so cold-launch URL clicks are never missed
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.servicesProvider = self

        // Discover installed browsers & reconcile shownBrowsers on startup
        browserService.refresh(customAppPaths: configStore.config.customAppPaths)
        reconcileInitialShownBrowsersIfNeeded()

        // Wire up live config hot-reload (kqueue, 0% CPU)
        configStore.onReload = { [weak self] newCfg in
            DispatchQueue.main.async {
                self?.applyConfigSideEffects(newCfg)
            }
        }
        configStore.onError = { message in
            NSLog("Vane ConfigStore error: %@", message)
        }
        configStore.startWatching()

        // Wire up menu bar actions
        menuBarController.onSelectPrimary = { [weak self] dest in
            self?.configStore.update { $0.primaryDestination = dest }
        }
        menuBarController.onDirectLaunchBrowser = { [weak self] dest in
            self?.launcher.launchBrowserAppOnly(dest)
        }
        menuBarController.onOpenClipboardPrimary = { [weak self] in
            self?.openClipboardURL(useAlternative: false)
        }
        menuBarController.onOpenClipboardPrompt = { [weak self] in
            self?.openClipboardURL(forcePrompt: true)
        }
        menuBarController.onOpenSettings = { [weak self] in
            self?.showSettingsWindow()
        }
        menuBarController.onOpenLog = { [weak self] in
            self?.showLogWindow()
        }
        menuBarController.onPreviewPrompt = { [weak self] in
            self?.showPreviewPrompt()
        }
        menuBarController.onTogglePause = { [weak self] in
            self?.menuBarController.isRulesPaused.toggle()
        }

        // Wire up global hotkeys
        hotkeyManager.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .toggleMenu:
                self.menuBarController.popUpMenu()
            case .openClipboardPrimary:
                self.openClipboardURL(useAlternative: false)
            case .openClipboardAlternative:
                self.openClipboardURL(useAlternative: true)
            }
        }
        hotkeyManager.apply(configStore.config.advanced.hotkeys)

        // Wire up live log updates
        routingLog.onUpdate = { [weak self] in
            self?.logController?.reloadData()
        }

        // Screen lock observer (zero polling)
        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(screenDidLock), name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(screenDidUnlock), name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)

        // Install minimal standard menu bar for Settings Cmd+C/V/W/Q shortcuts
        setupMainMenu()

        // Ensure launch-at-login state matches saved config
        lastAppliedConfig = configStore.config
        syncLaunchAtLogin(enabled: configStore.config.launchAtLogin)

        // Route any links queued during cold launch now that browsers/config/wiring are ready
        hasFinishedLaunching = true
        let queued = pendingLinks
        pendingLinks.removeAll()
        for link in queued {
            routeURL(link.url, sourceAppBundleID: link.sourceBundleID, isFnPressed: link.isFn)
        }

        // Surface any corrupt config load error after startup wiring completes
        if let loadError = configStore.lastLoadError {
            NSLog("Vane startup config warning: %@", loadError)
            DispatchQueue.main.async {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = "Could not load Vane configuration"
                alert.informativeText = loadError
                alert.addButton(withTitle: "OK")
                alert.runModal()
            }
        }

        // If user launched Vane directly with --settings flag (useful for testing), open Settings.
        // On a brand-new install where Vane isn't default browser yet and no URL launched it,
        // open Settings -> General once so the app isn't invisible on notched MacBooks.
        if CommandLine.arguments.contains("--settings") {
            showSettingsWindow()
        } else if CommandLine.arguments.contains("--preview-prompt") {
            showPreviewPrompt()
        } else if queued.isEmpty && !CommandLine.arguments.contains("--no-first-run") {
            let firstRunKey = "VaneHasCompletedFirstRun"
            let hasRunBefore = UserDefaults.standard.bool(forKey: firstRunKey)
            if !hasRunBefore {
                UserDefaults.standard.set(true, forKey: firstRunKey)
                if !browserService.isDefaultBrowser() {
                    showSettingsWindow(initialTab: .general)
                }
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        configStore.stopWatching()
        hotkeyManager.invalidate()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        menuBarController.temporarilyReveal()
        if !flag {
            showSettingsWindow()
        }
        return true
    }

    private func reconcileInitialShownBrowsersIfNeeded() {
        let reconciled = browserService.reconciledShownBrowsers(config: configStore.config)
        if configStore.config.shownBrowsers.isEmpty && !reconciled.isEmpty {
            configStore.update { $0.shownBrowsers = reconciled }
        }
    }

    private func applyConfigSideEffects(_ cfg: VaneConfig) {
        let prev = lastAppliedConfig
        lastAppliedConfig = cfg

        if cfg.showMenuBarIcon != prev.showMenuBarIcon {
            menuBarController.applyVisibility()
        }
        if cfg.advanced.hotkeys != prev.advanced.hotkeys {
            let previousFailures = hotkeyManager.failedRegistrations
            hotkeyManager.apply(cfg.advanced.hotkeys)
            if hotkeyManager.failedRegistrations != previousFailures {
                settingsController?.reloadCurrentTab()
            }
        }
        if cfg.launchAtLogin != prev.launchAtLogin {
            syncLaunchAtLogin(enabled: cfg.launchAtLogin)
        }
        settingsController?.refreshIfConfigChanged()
    }

    private func syncLaunchAtLogin(enabled: Bool) {
        // Use a standard user LaunchAgent plist (reliable for both Developer-ID and ad-hoc signed builds)
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.harshit.vane"
        let agentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        let plistURL = agentsDir.appendingPathComponent("\(bundleID).plist")

        if enabled {
            let bundlePath = Bundle.main.bundleURL.path
            guard bundlePath.hasSuffix(".app"),
                  !bundlePath.hasPrefix("/Volumes/"),
                  !bundlePath.contains("/AppTranslocation/") else {
                NSLog("Vane skipped creating LaunchAgent for non-installed bundle path: %@", bundlePath)
                return
            }
            let plist: [String: Any] = [
                "Label": bundleID,
                "AssociatedBundleIdentifiers": [bundleID],
                "ProgramArguments": ["/usr/bin/open", "-g", bundlePath],
                "RunAtLoad": true,
                "LimitLoadToSessionType": "Aqua"
            ]
            try? FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: plistURL, options: .atomic)
            }
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }

    @objc private func screenDidLock() { isScreenLocked = true }
    @objc private func screenDidUnlock() { isScreenLocked = false }

    // MARK: - Apple Event URL Interception

    private static func hasControlCharacters(_ str: String) -> Bool {
        str.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let rawString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              !rawString.isEmpty,
              !rawString.hasPrefix("-"),
              !Self.hasControlCharacters(rawString),
              let url = URL(string: rawString) else {
            return
        }

        // Extract sender app bundle ID from AppleEvent PID attribute
        let sourceBundleID = extractSourceAppBundleID(from: event)
        let isFn = NSEvent.modifierFlags.contains(.function)

        guard BrowserDiscovery.isValidLaunchURL(url) else {
            NSLog("Vane rejected disallowed incoming URL scheme: %@", url.scheme ?? "(none)")
            return
        }

        guard hasFinishedLaunching else {
            pendingLinks.append(PendingLink(url: url, sourceBundleID: sourceBundleID, isFn: isFn))
            return
        }

        routeURL(url, sourceAppBundleID: sourceBundleID, isFnPressed: isFn)
    }

    public func application(_ application: NSApplication, open urls: [URL]) {
        let isFn = NSEvent.modifierFlags.contains(.function)
        for url in urls where url.isFileURL {
            guard hasFinishedLaunching else {
                pendingLinks.append(PendingLink(url: url, sourceBundleID: nil, isFn: isFn))
                continue
            }
            routeURL(url, sourceAppBundleID: nil, isFnPressed: isFn)
        }
    }

    private func extractSourceAppBundleID(from event: NSAppleEventDescriptor) -> String? {
        let selfBundleID = Bundle.main.bundleIdentifier
        if let pidDesc = event.attributeDescriptor(forKeyword: AEKeyword(keySenderPIDAttr)) {
            let pid = pidDesc.int32Value
            if pid > 0, let running = NSRunningApplication(processIdentifier: pid),
               running.bundleIdentifier != selfBundleID {
                return running.bundleIdentifier
            }
        }
        // Best-effort fallback to frontmost non-Vane app
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != selfBundleID {
            return front.bundleIdentifier
        }
        return nil
    }

    // MARK: - Core Routing Entrypoint

    public func routeURL(
        _ url: URL,
        sourceAppBundleID: String?,
        isFnPressed: Bool = false,
        forcePrompt: Bool = false,
        forceBackground: Bool = false
    ) {
        guard url.isFileURL || BrowserDiscovery.isValidLaunchURL(url) else {
            NSLog("Vane rejected disallowed URL in routeURL: %@", url.scheme ?? "(none)")
            return
        }

        let cfg = configStore.config

        // If opt-in online short-URL expansion is enabled and host is a known shortener, expand async first
        if cfg.advanced.expandShortURLsOnline &&
            URLCleaner.isShortenerURL(url, customDomains: cfg.advanced.customShortenerDomains) {
            Task { @MainActor [weak self] in
                guard let self else { return }
                let expanded = await URLCleaner.expandShortURLIfNeeded(
                    url,
                    customDomains: cfg.advanced.customShortenerDomains
                )
                let preTrace: [String] = (expanded != url)
                    ? ["Expanded short URL online -> \(expanded.absoluteString)"]
                    : ["Short URL online expansion unchanged"]
                self.executeRouteSync(
                    expanded,
                    originalURL: url,
                    sourceAppBundleID: sourceAppBundleID,
                    isFnPressed: isFnPressed,
                    forcePrompt: forcePrompt,
                    forceBackground: forceBackground,
                    preTrace: preTrace
                )
            }
            return
        }

        executeRouteSync(
            url,
            originalURL: url,
            sourceAppBundleID: sourceAppBundleID,
            isFnPressed: isFnPressed,
            forcePrompt: forcePrompt,
            forceBackground: forceBackground,
            preTrace: []
        )
    }

    private func executeRouteSync(
        _ workingURL: URL,
        originalURL: URL,
        sourceAppBundleID: String?,
        isFnPressed: Bool,
        forcePrompt: Bool,
        forceBackground: Bool,
        preTrace: [String]
    ) {
        let cfg = configStore.config
        var evalCfg = cfg
        var extraPrefixTrace = preTrace
        if menuBarController.isRulesPaused {
            evalCfg.rules = []
            evalCfg.builtInAppOverrides = [:]
            extraPrefixTrace.append("Rules paused — skipped custom rules and built-in apps")
        }

        let ctx = RouteContext(
            originalURL: workingURL,
            sourceAppBundleID: sourceAppBundleID,
            isFnPressed: isFnPressed,
            isScreenLocked: isScreenLocked,
            selfBundleID: Bundle.main.bundleIdentifier ?? "dev.harshit.vane"
        )

        var decision = RuleEngine.resolve(
            context: ctx,
            config: evalCfg,
            installedBundleIDs: browserService.installedBundleIDs
        )
        decision.originalURL = originalURL
        decision.trace.insert(contentsOf: extraPrefixTrace, at: 0)

        // Never drop a link if a configured target browser was later uninstalled: fall back to Prompt
        if case .browser(let bundleID, _, _) = decision.destination,
           browserService.appURL(for: bundleID) == nil {
            let fallbackDest: Destination = (isScreenLocked && cfg.prompt.skipWhenScreenLocked)
                ? cfg.alternativeDestination
                : .prompt
            let fallbackNote = fallbackDest == .prompt
                ? "Target browser \(bundleID) not installed -> falling back to Prompt"
                : "Target browser \(bundleID) not installed (screen locked) -> falling back to Alternative destination"
            decision.destination = fallbackDest
            decision.trace.append(fallbackNote)
        }

        if forcePrompt {
            decision.destination = .prompt
            decision.matchedRuleName = "Forced Prompt"
            decision.trace.append("Forced Prompt override")
        }

        let openInBg = forceBackground || decision.openInBackground

        if decision.destination == .prompt {
            enqueuePrompt(PendingPromptRequest(
                url: decision.finalURL,
                config: cfg,
                decision: decision,
                sourceAppBundleID: sourceAppBundleID,
                openInBackground: openInBg
            ))
        } else {
            openAndRecord(
                decision: decision,
                destination: decision.destination,
                openInBackground: openInBg,
                forceNewWindow: decision.forceNewWindow,
                sourceAppBundleID: sourceAppBundleID
            )
        }
    }

    private func enqueuePrompt(_ request: PendingPromptRequest) {
        promptQueue.append(request)
        presentNextPromptIfNeeded()
    }

    private func presentNextPromptIfNeeded() {
        guard !isShowingPrompt, !promptQueue.isEmpty else { return }
        isShowingPrompt = true
        let req = promptQueue.removeFirst()
        if let decision = req.decision, !decision.finalURL.isFileURL {
            BrowserLauncher.copyToClipboard(decision.finalURL)
        }

        pickerController.show(url: req.url, config: req.config, isPreview: req.decision == nil) { [weak self] action in
            guard let self else { return }
            if let decision = req.decision {
                switch action {
                case .open(let dest, let bg, let newWin):
                    self.openAndRecord(
                        decision: decision,
                        destination: dest,
                        openInBackground: bg || req.openInBackground,
                        forceNewWindow: newWin || decision.forceNewWindow,
                        sourceAppBundleID: req.sourceAppBundleID
                    )

                case .openAndSaveDomainRule(let dest, let domain):
                    self.addQuickDomainRule(domain: domain, destination: dest)
                    self.openAndRecord(
                        decision: decision,
                        destination: dest,
                        openInBackground: req.openInBackground,
                        forceNewWindow: decision.forceNewWindow,
                        sourceAppBundleID: req.sourceAppBundleID
                    )

                case .dismissed:
                    self.recordDecision(decision, finalDest: .prompt, sourceApp: req.sourceAppBundleID)
                }
            }
            self.isShowingPrompt = false
            self.presentNextPromptIfNeeded()
        }
    }

    private func openAndRecord(
        decision: RouteDecision,
        destination: Destination,
        openInBackground: Bool,
        forceNewWindow: Bool,
        sourceAppBundleID: String?
    ) {
        launcher.open(
            url: decision.finalURL,
            in: destination,
            openInBackground: openInBackground,
            forceNewWindow: forceNewWindow
        )
        recordDecision(decision, finalDest: destination, sourceApp: sourceAppBundleID)
    }

    private func recordDecision(_ decision: RouteDecision, finalDest: Destination, sourceApp: String?) {
        routingLog.record(RoutingLogEntry(
            decision: decision,
            sourceAppBundleID: sourceApp,
            destination: finalDest,
            destinationDisplayName: browserService.displayName(for: finalDest)
        ))
    }

    public func addQuickDomainRule(domain: String, destination: Destination) {
        let rule = RoutingRule(
            name: domain,
            enabled: true,
            destination: destination,
            urlMatchers: [URLMatcher(kind: .domain, pattern: domain)],
            sampleURL: "https://\(domain)"
        )
        configStore.update { cfg in
            cfg.rules.insert(rule, at: 0)
        }
    }

    // MARK: - Clipboard & macOS Services

    public func openClipboardURL(useAlternative: Bool = false, forcePrompt: Bool = false) {
        guard let first = routableURLs(from: .general).first else {
            NSSound.beep()
            return
        }
        routeURL(
            first,
            sourceAppBundleID: nil,
            isFnPressed: useAlternative,
            forcePrompt: forcePrompt
        )
    }

    @objc public func openURLsFromService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        handleServicePasteboard(pboard, forcePrompt: NSEvent.modifierFlags.contains(.option), error: error)
    }

    @objc public func openURLsWithPromptFromService(
        _ pboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        handleServicePasteboard(pboard, forcePrompt: true, error: error)
    }

    private func handleServicePasteboard(
        _ pboard: NSPasteboard,
        forcePrompt: Bool,
        error: AutoreleasingUnsafeMutablePointer<NSString?>
    ) {
        let urls = routableURLs(from: pboard)

        // Deduplicate while preserving FIFO order.
        var seen = Set<URL>()
        let uniqueURLs = urls.filter { seen.insert($0).inserted }

        guard !uniqueURLs.isEmpty else {
            error.pointee = "No valid http or https URLs were found." as NSString
            return
        }

        let inBg = NSEvent.modifierFlags.contains(.shift)
        for url in uniqueURLs {
            routeURL(url, sourceAppBundleID: nil, forcePrompt: forcePrompt, forceBackground: inBg)
        }
    }

    /// Prefers URL objects and public.url strings before falling back to extracting links from plain text.
    private func routableURLs(from pboard: NSPasteboard) -> [URL] {
        let objects = pboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        let allowed = objects.filter { BrowserDiscovery.isValidLaunchURL($0) }
        if !allowed.isEmpty {
            return allowed
        }
        if let urlString = pboard.string(forType: .URL),
           let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
           BrowserDiscovery.isValidLaunchURL(url) {
            return [url]
        }
        guard let text = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return []
        }
        return extractURLs(from: text)
    }

    private func extractURLs(from text: String) -> [URL] {
        var found: [URL] = []
        if let detector = linkDetector {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, options: [], range: range) {
                if let url = match.url, BrowserDiscovery.isValidLaunchURL(url) {
                    found.append(url)
                }
            }
        }
        if found.isEmpty, let direct = URL(string: text), BrowserDiscovery.isValidLaunchURL(direct) {
            found.append(direct)
        }
        return found
    }

    // MARK: - On-Demand Windows (Deallocated Cleanly on Close)

    public func showSettingsWindow(initialTab: SettingsWindowController.Tab = .browsers) {
        if let existing = settingsController {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = SettingsWindowController(
            configStore: configStore,
            browserService: browserService,
            hotkeyManager: hotkeyManager,
            initialTab: initialTab,
            onPreviewPrompt: { [weak self] in self?.showPreviewPrompt() }
        )
        controller.onClose = { [weak self] in
            self?.settingsController = nil
        }
        settingsController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        browserService.refreshInBackground(customAppPaths: configStore.config.customAppPaths) { [weak self] in
            self?.settingsController?.reloadCurrentTab()
        }
    }

    public func showPreviewPrompt() {
        let sampleURL = URL(string: "https://example.com/articles/hello-vane")!
        enqueuePrompt(PendingPromptRequest(
            url: sampleURL,
            config: configStore.config,
            decision: nil,
            sourceAppBundleID: nil,
            openInBackground: false
        ))
    }

    public func showLogWindow() {
        if let existing = logController {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let controller = RoutingLogWindowController(
            routingLog: routingLog,
            onReopen: { [weak self] url in
                self?.routeURL(url, sourceAppBundleID: nil, forcePrompt: true)
            },
            onCreateDomainRule: { [weak self] domain, dest in
                self?.addQuickDomainRule(domain: domain, destination: dest)
            }
        )
        controller.onClose = { [weak self] in
            self?.logController = nil
        }
        logController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Minimal Standard Menu Bar (for Cmd+C/V/X/A/W/Q in Settings)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Vane", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        let winMenuItem = NSMenuItem()
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        winMenuItem.submenu = winMenu
        mainMenu.addItem(winMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsFromMenu() {
        showSettingsWindow()
    }
}
