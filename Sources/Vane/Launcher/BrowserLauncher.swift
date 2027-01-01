import AppKit
import Foundation
import VaneCore

@MainActor
public final class BrowserLauncher {
    private let browserService: BrowserService

    public init(browserService: BrowserService) {
        self.browserService = browserService
    }

    public func open(
        url: URL,
        in destination: Destination,
        openInBackground: Bool = false,
        forceNewWindow: Bool = false
    ) {
        switch destination {
        case .prompt:
            // Caller handles .prompt via PickerPanelController
            return

        case .app(let bundleID):
            guard let appURL = browserService.appURL(for: bundleID) else {
                openInFallbackBrowser(url, missingBundleID: bundleID, inBackground: openInBackground)
                return
            }
            openDirectly(url, with: appURL, inBackground: openInBackground)

        case .browser(let bundleID, let profileDir, _):
            guard let appURL = browserService.appURL(for: bundleID) else {
                openInFallbackBrowser(url, missingBundleID: bundleID, inBackground: openInBackground)
                return
            }

            if let prof = profileDir, !prof.isEmpty, !BrowserDiscovery.isValidProfileDirectory(prof) {
                NSLog("Vane rejected invalid profile directory for %@", bundleID)
                return
            }

            // Only enter the CLI-args path when BrowserDiscovery actually emits CLI flags
            // (so Safari/WebKit/Arc never drop URLs when forceNewWindow is true).
            let cliFlags = BrowserDiscovery.launchArguments(
                for: destination,
                url: nil,
                forceNewWindow: forceNewWindow
            )
            if cliFlags.isEmpty {
                openDirectly(url, with: appURL, inBackground: openInBackground)
                return
            }

            let cliArgs = BrowserDiscovery.launchArguments(
                for: destination,
                url: url,
                forceNewWindow: forceNewWindow
            )
            guard !cliArgs.isEmpty else {
                NSLog("Vane rejected invalid URL for CLI browser launch: %@", url.scheme ?? "(none)")
                return
            }

            let spec = BrowserDiscovery.spec(for: bundleID)
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = !openInBackground
            cfg.arguments = cliArgs
            // Ensure running instances receive CLI flags instead of LaunchServices silently dropping them.
            if spec?.family == .chromium || spec?.family == .opera || spec?.family == .gecko {
                cfg.createsNewApplicationInstance = true
            }
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { _, error in
                if let error {
                    NSLog("Vane failed to launch %@: %@", bundleID, error.localizedDescription)
                }
            }
        }
    }

    private func openDirectly(_ url: URL, with appURL: URL, inBackground: Bool) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = !inBackground
        NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
    }

    private func openInFallbackBrowser(_ url: URL, missingBundleID: String, inBackground: Bool) {
        NSLog("Vane could not locate app for bundle ID %@", missingBundleID)
        // Never fall back to bare NSWorkspace.shared.open(url), which loops back into Vane when Vane is default browser.
        guard url.isFileURL || BrowserDiscovery.isValidLaunchURL(url),
              let fallbackURL = browserService.fallbackBrowserAppURL() else { return }
        openDirectly(url, with: fallbackURL, inBackground: inBackground)
    }

    /// Launches a browser/profile directly without a URL (Option-click in Menu Bar).
    public func launchBrowserAppOnly(_ destination: Destination) {
        switch destination {
        case .app(let bundleID):
            guard let appURL = browserService.appURL(for: bundleID) else { return }
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())

        case .browser(let bundleID, let profileDir, _):
            guard let appURL = browserService.appURL(for: bundleID) else { return }
            if let prof = profileDir, !prof.isEmpty, !BrowserDiscovery.isValidProfileDirectory(prof) {
                NSLog("Vane rejected invalid profile directory for %@", bundleID)
                return
            }

            let args = BrowserDiscovery.launchArguments(for: destination, url: nil, forceNewWindow: false)
            let cfg = NSWorkspace.OpenConfiguration()
            if !args.isEmpty {
                let spec = BrowserDiscovery.spec(for: bundleID)
                cfg.arguments = args
                if spec?.family == .chromium || spec?.family == .opera || spec?.family == .gecko {
                    cfg.createsNewApplicationInstance = true
                }
            }
            NSWorkspace.shared.openApplication(at: appURL, configuration: cfg) { _, error in
                if let error {
                    NSLog("Vane failed to launch %@: %@", bundleID, error.localizedDescription)
                }
            }

        default:
            return
        }
    }

    public static func copyToClipboard(_ url: URL) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(url.absoluteString, forType: .string)
    }
}
