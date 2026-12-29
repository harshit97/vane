import AppKit
import Foundation
import ServiceManagement
import VaneCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    public let configStore = ConfigStore()
    public let browserService = BrowserService()
    public let ruleEngine = RuleEngine()
    public private(set) lazy var launcher = BrowserLauncher(browserService: browserService)
    public private(set) lazy var pickerController = PickerPanelController(browserService: browserService)
    public private(set) lazy var menuBarController = MenuBarController(configStore: configStore, browserService: browserService)
    public private(set) lazy var hotkeyManager = GlobalHotkeyManager()
    public private(set) lazy var historyStore = HistoryStore(loadPersisted: configStore.config.advanced.storeHistory)

    // Strictly on-demand window controllers — deallocated immediately on windowWillClose to keep RSS < 15 MB.
    private var settingsController: SettingsWindowController?
    private var logController: LogAndHistoryWindowController?
    private var historyController: LogAndHistoryWindowController?

    private var isScreenLocked: Bool = false
    private var hasFinishedLaunching: Bool = false
    private var isHotkeyManagerLoaded: Bool = false
    private var pendingAppleEvents: [PendingAppleEvent] = []
    private var promptQueue: [PendingPromptRequest] = []
    private var isShowingPrompt: Bool = false
    private lazy var lastAppliedConfig: VaneConfig = configStore.config
    private lazy var linkDetector: NSDataDetector? = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private enum PendingAppleEvent {
        case route(url: URL, sourceBundleID: String?, isFn: Bool, isOption: Bool, isAirDrop: Bool)
        case showSettings
        case showPreview
    }

    private struct PendingPromptRequest {
        let url: URL
        let config: VaneConfig
        let isPreview: Bool
        let decision: RouteDecision?
        let originalURL: URL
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
        menuBarController.onOpenHistory = { [weak self] in
            self?.showHistoryWindow()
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
        isHotkeyManagerLoaded = true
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
        hotkeyManager.onRegistrationsChanged = { [weak self] in
            self?.settingsController?.refreshFromConfig()
        }
        hotkeyManager.apply(configStore.config.advanced.hotkeys)

        // Wire up live log updates
        historyStore.onUpdate = { [weak self] in
            DispatchQueue.main.async {
                self?.logController?.reloadData()
                self?.historyController?.reloadData()
            }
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

        // Drain any Apple Events queued during cold launch now that browsers/config/wiring are ready
        hasFinishedLaunching = true
        let queued = pendingAppleEvents
        pendingAppleEvents.removeAll()
        for pending in queued {
            switch pending {
            case .route(let url, let sourceBundleID, let isFn, let isOption, let isAirDrop):
                routeURL(
                    url,
                    sourceAppBundleID: sourceBundleID,
                    isFnPressed: isFn,
                    isOptionPressed: isOption,
                    isAirDrop: isAirDrop
                )
            case .showSettings:
                showSettingsWindow()
            case .showPreview:
                showPreviewPrompt()
            }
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
        if isHotkeyManagerLoaded {
            hotkeyManager.invalidate()
        }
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

        if cfg.showMenuBarIcon != prev.showMenuBarIcon || cfg.menuBarIconStyle != prev.menuBarIconStyle {
            menuBarController.applyVisibility()
        }
        if cfg.advanced.hotkeys != prev.advanced.hotkeys {
            hotkeyManager.apply(cfg.advanced.hotkeys)
        }
        let hadTransforms = prev.advanced.globalTransformEnabled || prev.rules.contains(where: { $0.transformEnabled })
        let hasTransforms = cfg.advanced.globalTransformEnabled || cfg.rules.contains(where: { $0.transformEnabled })
        if hadTransforms && !hasTransforms {
            ruleEngine.transformer.releaseIfUnused()
        }
        if cfg.advanced.storeHistory && !prev.advanced.storeHistory {
            historyStore.loadFromDisk()
        }
        if cfg.launchAtLogin != prev.launchAtLogin {
            syncLaunchAtLogin(enabled: cfg.launchAtLogin)
        }
        settingsController?.refreshFromConfig()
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

        // Always unregister legacy SMAppService.mainApp so Vane never double-launches.
        let service = SMAppService.mainApp
        if service.status == .enabled {
            try? service.unregister()
        }
    }

    @objc private func screenDidLock() { isScreenLocked = true }
    @objc private func screenDidUnlock() { isScreenLocked = false }

    // MARK: - Apple Event URL Interception

    private static func hasControlCharacters(_ str: String) -> Bool {
        str.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
    }

    private static func isAllowedRoutableURL(_ url: URL, allowMailto: Bool) -> Bool {
        let raw = url.absoluteString
        guard !raw.isEmpty, !raw.hasPrefix("-"), !hasControlCharacters(raw),
              let scheme = url.scheme?.lowercased() else {
            return false
        }
        if scheme == "http" || scheme == "https" {
            guard let host = url.host, !host.isEmpty, !host.hasPrefix("-") else {
                return false
            }
            return true
        }
        if allowMailto && scheme == "mailto" {
            return true
        }
        return false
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
        let isAirDrop = (sourceBundleID?.lowercased() == "com.apple.sharingd")
        let flags = NSEvent.modifierFlags
        let isFn = flags.contains(.function)
        let isOption = flags.contains(.option)

        // Handle custom vane:// URL scheme
        if url.scheme?.lowercased() == "vane" {
            handleVaneSchemeURL(url, sourceBundleID: sourceBundleID, isFn: isFn, isOption: isOption)
            return
        }

        guard Self.isAllowedRoutableURL(url, allowMailto: true) else {
            NSLog("Vane rejected disallowed incoming URL scheme: %@", url.scheme ?? "(none)")
            return
        }

        guard hasFinishedLaunching else {
            pendingAppleEvents.append(.route(
                url: url,
                sourceBundleID: sourceBundleID,
                isFn: isFn,
                isOption: isOption,
                isAirDrop: isAirDrop
            ))
            return
        }

        routeURL(
            url,
            sourceAppBundleID: sourceBundleID,
            isFnPressed: isFn,
            isOptionPressed: isOption,
            isAirDrop: isAirDrop
        )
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

    private func handleVaneSchemeURL(_ url: URL, sourceBundleID: String?, isFn: Bool, isOption: Bool) {
        let host = url.host?.lowercased() ?? ""
        switch host {
        case "settings":
            if hasFinishedLaunching {
                showSettingsWindow()
            } else {
                pendingAppleEvents.append(.showSettings)
            }
        case "preview":
            if hasFinishedLaunching {
                showPreviewPrompt()
            } else {
                pendingAppleEvents.append(.showPreview)
            }
        case "open":
            guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  let targetStr = comps.queryItems?.first(where: { $0.name == "url" })?.value,
                  !targetStr.isEmpty,
                  !targetStr.hasPrefix("-"),
                  !Self.hasControlCharacters(targetStr),
                  let targetURL = URL(string: targetStr),
                  Self.isAllowedRoutableURL(targetURL, allowMailto: false) else {
                NSLog("Vane rejected invalid vane://open target")
                return
            }
            // Do not trust unauthenticated `source=extension` query parameter to bypass rules or force privileged behavior.
            guard hasFinishedLaunching else {
                pendingAppleEvents.append(.route(
                    url: targetURL,
                    sourceBundleID: sourceBundleID,
                    isFn: isFn,
                    isOption: isOption,
                    isAirDrop: false
                ))
                return
            }
            routeURL(
                targetURL,
                sourceAppBundleID: sourceBundleID,
                isFnPressed: isFn,
                isOptionPressed: isOption,
                isAirDrop: false
            )
        default:
            NSLog("Vane ignored unknown vane:// action: %@", host)
        }
    }

    // MARK: - Core Routing Entrypoint

    public func routeURL(
        _ url: URL,
        sourceAppBundleID: String?,
        isFnPressed: Bool = false,
        isOptionPressed: Bool = false,
        isAirDrop: Bool = false,
        forcePrompt: Bool = false,
        forceBackground: Bool = false
    ) {
        guard Self.isAllowedRoutableURL(url, allowMailto: true) else {
            NSLog("Vane rejected disallowed URL in routeURL: %@", url.scheme ?? "(none)")
            return
        }

        let cfg = configStore.config

        // If opt-in online short-URL expansion is enabled and host is a known shortener, expand async first
        if cfg.advanced.expandShortURLsOnline &&
            url.scheme?.lowercased() != "mailto" &&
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
                    isOptionPressed: isOptionPressed,
                    isAirDrop: isAirDrop,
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
            isOptionPressed: isOptionPressed,
            isAirDrop: isAirDrop,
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
        isOptionPressed: Bool,
        isAirDrop: Bool,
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
            isOptionPressed: isOptionPressed,
            isAirDrop: isAirDrop,
            isScreenLocked: isScreenLocked,
            selfBundleID: Bundle.main.bundleIdentifier ?? "dev.harshit.vane"
        )

        var decision = ruleEngine.resolve(
            context: ctx,
            config: evalCfg,
            installedBundleIDs: browserService.installedBundleIDs
        )
        if !extraPrefixTrace.isEmpty {
            decision = RouteDecision(
                originalURL: originalURL,
                finalURL: decision.finalURL,
                destination: decision.destination,
                matchedRuleName: decision.matchedRuleName,
                openInBackground: decision.openInBackground,
                forceNewWindow: decision.forceNewWindow,
                trace: extraPrefixTrace + decision.trace,
                elapsedMicroseconds: decision.elapsedMicroseconds
            )
        }

        // Never drop a link if a configured target browser was later uninstalled: fall back to Prompt
        if case .browser(let bundleID, _, _) = decision.destination,
           browserService.appURL(for: bundleID) == nil {
            let fallbackDest: Destination = (isScreenLocked && cfg.prompt.skipWhenScreenLocked)
                ? cfg.alternativeDestination
                : .prompt
            let fallbackNote = fallbackDest == .prompt
                ? "Target browser \(bundleID) not installed -> falling back to Prompt"
                : "Target browser \(bundleID) not installed (screen locked) -> falling back to Alternative destination"
            decision = RouteDecision(
                originalURL: originalURL,
                finalURL: decision.finalURL,
                destination: fallbackDest,
                matchedRuleName: decision.matchedRuleName,
                openInBackground: decision.openInBackground,
                forceNewWindow: decision.forceNewWindow,
                trace: decision.trace + [fallbackNote],
                elapsedMicroseconds: decision.elapsedMicroseconds
            )
        }

        if forcePrompt {
            decision = RouteDecision(
                originalURL: originalURL,
                finalURL: decision.finalURL,
                destination: .prompt,
                matchedRuleName: "Forced Prompt",
                openInBackground: forceBackground || decision.openInBackground,
                forceNewWindow: decision.forceNewWindow,
                trace: decision.trace + ["Forced Prompt override"],
                elapsedMicroseconds: decision.elapsedMicroseconds
            )
        }

        let openInBg = forceBackground || decision.openInBackground

        if decision.destination == .prompt {
            enqueuePrompt(PendingPromptRequest(
                url: decision.finalURL,
                config: cfg,
                isPreview: false,
                decision: decision,
                originalURL: originalURL,
                sourceAppBundleID: sourceAppBundleID,
                openInBackground: openInBg
            ))
        } else {
            openAndRecord(
                decision: decision,
                originalURL: originalURL,
                destination: decision.destination,
                openInBackground: openInBg,
                forceNewWindow: decision.forceNewWindow,
                sourceAppBundleID: sourceAppBundleID,
                extrasConfig: cfg.extras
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

        pickerController.show(url: req.url, config: req.config, isPreview: req.isPreview) { [weak self] action in
            guard let self else { return }
            if let decision = req.decision {
                switch action {
                case .open(let dest, let bg, let newWin):
                    self.openAndRecord(
                        decision: decision,
                        originalURL: req.originalURL,
                        destination: dest,
                        openInBackground: bg || req.openInBackground,
                        forceNewWindow: newWin || decision.forceNewWindow,
                        sourceAppBundleID: req.sourceAppBundleID,
                        extrasConfig: req.config.extras
                    )

                case .openAndSaveDomainRule(let dest, let domain):
                    self.addQuickDomainRule(domain: domain, destination: dest)
                    self.openAndRecord(
                        decision: decision,
                        originalURL: req.originalURL,
                        destination: dest,
                        openInBackground: req.openInBackground,
                        forceNewWindow: decision.forceNewWindow,
                        sourceAppBundleID: req.sourceAppBundleID,
                        extrasConfig: req.config.extras
                    )

                case .copyURL:
                    self.launcher.copyURLToClipboard(decision.finalURL, extras: req.config.extras)
                    self.recordDecision(decision, originalURL: req.originalURL, finalDest: .copyURL, sourceApp: req.sourceAppBundleID)

                case .dismissed:
                    self.recordDecision(decision, originalURL: req.originalURL, finalDest: .prompt, sourceApp: req.sourceAppBundleID)
                }
            }
            self.isShowingPrompt = false
            self.presentNextPromptIfNeeded()
        }
    }

    private func openAndRecord(
        decision: RouteDecision,
        originalURL: URL,
        destination: Destination,
        openInBackground: Bool,
        forceNewWindow: Bool,
        sourceAppBundleID: String?,
        extrasConfig: ExtrasConfig
    ) {
        launcher.open(
            url: decision.finalURL,
            in: destination,
            openInBackground: openInBackground,
            forceNewWindow: forceNewWindow,
            sourceAppBundleID: sourceAppBundleID,
            extrasConfig: extrasConfig
        )
        recordDecision(decision, originalURL: originalURL, finalDest: destination, sourceApp: sourceAppBundleID)
    }

    private func recordDecision(
        _ decision: RouteDecision,
        originalURL: URL,
        finalDest: Destination,
        sourceApp: String?
    ) {
        let entry = RoutingLogEntry(
            originalURL: originalURL.absoluteString,
            finalURL: decision.finalURL.absoluteString,
            sourceAppBundleID: sourceApp,
            destinationKey: finalDest.idKey,
            destinationDisplayName: browserService.displayName(for: finalDest),
            matchedRuleName: decision.matchedRuleName,
            trace: decision.trace,
            elapsedMicroseconds: decision.elapsedMicroseconds
        )
        historyStore.record(entry, persistToHistory: configStore.config.advanced.storeHistory)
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
        settingsController?.refreshFromConfig()
    }

    // MARK: - Clipboard & macOS Services

    public func openClipboardURL(useAlternative: Bool = false, forcePrompt: Bool = false) {
        let pboard = NSPasteboard.general
        var firstURL: URL?

        if let objects = pboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            firstURL = objects.first { Self.isAllowedRoutableURL($0, allowMailto: false) }
        }
        if firstURL == nil, let urlString = pboard.string(forType: .URL),
           let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
           Self.isAllowedRoutableURL(url, allowMailto: false) {
            firstURL = url
        }
        if firstURL == nil,
           let raw = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            firstURL = extractURLs(from: raw).first
        }

        guard let first = firstURL else {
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
        var urls: [URL] = []

        // Prefer public.url objects/strings before falling back to plain text extraction.
        if let objects = pboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] {
            for url in objects where Self.isAllowedRoutableURL(url, allowMailto: false) {
                urls.append(url)
            }
        }
        if urls.isEmpty, let urlString = pboard.string(forType: .URL),
           let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
           Self.isAllowedRoutableURL(url, allowMailto: false) {
            urls.append(url)
        }
        if urls.isEmpty, let text = pboard.string(forType: .string) {
            urls = extractURLs(from: text)
        }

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

    private func extractURLs(from text: String) -> [URL] {
        var found: [URL] = []
        if let detector = linkDetector {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, options: [], range: range) {
                if let url = match.url,
                   let scheme = url.scheme?.lowercased(),
                   scheme == "http" || scheme == "https" {
                    found.append(url)
                }
            }
        }
        if found.isEmpty, let direct = URL(string: text),
           let scheme = direct.scheme?.lowercased(),
           scheme == "http" || scheme == "https" {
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
            ruleEngine: ruleEngine,
            historyStore: historyStore,
            hotkeyManager: hotkeyManager,
            initialTab: initialTab,
            onPreviewPrompt: { [weak self] in self?.showPreviewPrompt() }
        )
        controller.onClose = { [weak self] in
            // Explicitly drop strong reference & return freed malloc pages to macOS immediately
            self?.settingsController = nil
            self?.browserService.clearIconCache()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                malloc_zone_pressure_relief(nil, 0)
            }
        }
        settingsController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        browserService.refreshInBackground(customAppPaths: configStore.config.customAppPaths) { [weak self] in
            self?.settingsController?.refreshFromConfig()
        }
    }

    public func showPreviewPrompt() {
        let sampleURL = URL(string: "https://example.com/articles/hello-vane")!
        enqueuePrompt(PendingPromptRequest(
            url: sampleURL,
            config: configStore.config,
            isPreview: true,
            decision: nil,
            originalURL: sampleURL,
            sourceAppBundleID: nil,
            openInBackground: false
        ))
    }

    public func showLogWindow() {
        showLogOrHistoryWindow(mode: .log)
    }

    public func showHistoryWindow() {
        showLogOrHistoryWindow(mode: .history)
    }

    private func showLogOrHistoryWindow(mode: LogAndHistoryWindowController.Mode) {
        let existing: LogAndHistoryWindowController? = (mode == .log) ? logController : historyController
        if let existing {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let ctrl = LogAndHistoryWindowController(
            mode: mode,
            historyStore: historyStore,
            configStore: configStore,
            onReopen: { [weak self] url, dest in
                self?.routeURL(url, sourceAppBundleID: nil, forcePrompt: dest == .prompt)
            },
            onCreateDomainRule: { [weak self] domain, dest in
                self?.addQuickDomainRule(domain: domain, destination: dest)
            }
        )
        ctrl.onClose = { [weak self] in
            if mode == .log {
                self?.logController = nil
            } else {
                self?.historyController = nil
            }
        }
        if mode == .log {
            logController = ctrl
        } else {
            historyController = ctrl
        }
        ctrl.showWindow(nil)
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
