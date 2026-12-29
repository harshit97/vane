import AppKit
import Darwin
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
        forceNewWindow: Bool = false,
        sourceAppBundleID: String? = nil,
        extrasConfig: ExtrasConfig = ExtrasConfig()
    ) {
        switch destination {
        case .prompt:
            // Caller handles .prompt via PickerPanelController
            return

        case .copyURL:
            copyURLToClipboard(url, extras: extrasConfig)
            return

        case .shortcut(let shortcutName):
            runAppleShortcut(name: shortcutName, url: url, sourceAppBundleID: sourceAppBundleID)
            return

        case .app(let bundleID):
            guard let appURL = browserService.appURL(for: bundleID) else {
                // Never fall back to bare NSWorkspace.shared.open(url), which loops back into Vane when Vane is default browser.
                NSLog("Vane could not locate app for bundle ID %@", bundleID)
                if let scheme = url.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   let fallbackURL = browserService.fallbackBrowserAppURL() {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = !openInBackground
                    NSWorkspace.shared.open([url], withApplicationAt: fallbackURL, configuration: cfg)
                }
                return
            }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = !openInBackground
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)

        case .browser(let bundleID, let profileDir, _):
            guard let appURL = browserService.appURL(for: bundleID) else {
                NSLog("Vane could not locate browser for bundle ID %@", bundleID)
                if let scheme = url.scheme?.lowercased(),
                   (scheme == "http" || scheme == "https"),
                   let fallbackURL = browserService.fallbackBrowserAppURL() {
                    let cfg = NSWorkspace.OpenConfiguration()
                    cfg.activates = !openInBackground
                    NSWorkspace.shared.open([url], withApplicationAt: fallbackURL, configuration: cfg)
                }
                return
            }

            // mailto: cannot be passed reliably via Chromium/Gecko profile or private CLI flags;
            // hand it straight to the chosen app via NSWorkspace so it is never dropped.
            if url.scheme?.lowercased() == "mailto" {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = !openInBackground
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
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
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = !openInBackground
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
                return
            }

            guard BrowserDiscovery.isValidLaunchURL(url) else {
                NSLog("Vane rejected non-HTTP(S) or invalid URL for CLI browser launch: %@", url.scheme ?? "(none)")
                return
            }

            let cliArgs = BrowserDiscovery.launchArguments(
                for: destination,
                url: url,
                forceNewWindow: forceNewWindow
            )
            guard !cliArgs.isEmpty else {
                NSLog("Vane produced empty CLI launch arguments for %@", bundleID)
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

    public static func formattedCopyString(for url: URL, extras: ExtrasConfig) -> String {
        var finalURL = url
        if extras.removeTrackingOnCopy {
            finalURL = URLCleaner.stripTrackingParameters(finalURL)
        }
        if extras.convertMusicToSonglink, let songlink = URLCleaner.convertMusicURLToSonglink(finalURL) {
            finalURL = songlink
        }
        var stringToCopy = finalURL.absoluteString
        if extras.stripMailtoOnCopy {
            stringToCopy = URLCleaner.stripMailtoPrefix(stringToCopy)
        }
        return stringToCopy
    }

    public func copyURLToClipboard(_ url: URL, extras: ExtrasConfig) {
        let stringToCopy = Self.formattedCopyString(for: url, extras: extras)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(stringToCopy, forType: .string)
    }

    private func runAppleShortcut(name: String, url: URL, sourceAppBundleID: String?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("-"),
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            NSLog("Vane rejected invalid Apple Shortcut name")
            return
        }

        let payloadString = url.absoluteString
        let sourceApp = sourceAppBundleID ?? ""

        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            proc.arguments = ["run", trimmed]
            let payload: [String: String] = [
                "url": payloadString,
                "sourceApp": sourceApp
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload) {
                let pipe = Pipe()
                proc.standardInput = pipe
                // Prevent SIGPIPE crash if `/usr/bin/shortcuts` exits before reading stdin
                _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                do {
                    try proc.run()
                } catch {
                    try? pipe.fileHandleForWriting.close()
                    try? pipe.fileHandleForReading.close()
                    NSLog("Vane failed to launch shortcut '%@': %@", trimmed, error.localizedDescription)
                    return
                }
                do {
                    try pipe.fileHandleForWriting.write(contentsOf: data)
                } catch {
                    NSLog("Vane failed writing stdin to shortcut '%@': %@", trimmed, error.localizedDescription)
                }
                try? pipe.fileHandleForWriting.close()
            } else {
                do {
                    try proc.run()
                } catch {
                    NSLog("Vane failed to launch shortcut '%@': %@", trimmed, error.localizedDescription)
                }
            }
        }
    }
}
