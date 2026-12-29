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

        case .browser(let bundleID, let profileDir, let isPrivate):
            guard let appURL = browserService.appURL(for: bundleID) else {
                NSLog("Vane could not locate browser for bundle ID %@", bundleID)
                return
            }

            if let prof = profileDir, !prof.isEmpty, !BrowserDiscovery.isValidProfileDirectory(prof) {
                NSLog("Vane rejected invalid profile directory for %@", bundleID)
                return
            }

            let needsCLIArgs = (profileDir != nil && !profileDir!.isEmpty) || isPrivate || forceNewWindow
            if !needsCLIArgs {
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
            launchViaOpenCommand(
                appURL: appURL,
                bundleID: bundleID,
                args: cliArgs,
                openInBackground: openInBackground,
                needsNewInstanceForProfile: (profileDir != nil || isPrivate)
            )
        }
    }

    /// Launches a browser/profile directly without a URL (Option-click in Menu Bar).
    public func launchBrowserAppOnly(_ destination: Destination) {
        guard case .browser(let bundleID, let profileDir, let isPrivate) = destination,
              let appURL = browserService.appURL(for: bundleID) else {
            if case .app(let bundleID) = destination,
               let appURL = browserService.appURL(for: bundleID) {
                NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            }
            return
        }

        if (profileDir == nil || profileDir!.isEmpty) && !isPrivate {
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            return
        }

        let spec = BrowserDiscovery.spec(for: bundleID)
        var args: [String] = []
        if let prof = profileDir, !prof.isEmpty {
            guard BrowserDiscovery.isValidProfileDirectory(prof) else {
                NSLog("Vane rejected invalid profile directory for %@", bundleID)
                return
            }
            if spec?.family == .chromium {
                args.append("--profile-directory=\(prof)")
            } else if spec?.family == .gecko {
                args.append("-P")
                args.append(prof)
            }
        }
        if isPrivate, let flag = spec?.privateFlag {
            args.append(flag)
        }
        launchViaOpenCommand(
            appURL: appURL,
            bundleID: bundleID,
            args: args,
            openInBackground: false,
            needsNewInstanceForProfile: true
        )
    }

    public func copyURLToClipboard(_ url: URL, extras: ExtrasConfig) {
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
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(stringToCopy, forType: .string)
    }

    private func launchViaOpenCommand(
        appURL: URL,
        bundleID: String,
        args: [String],
        openInBackground: Bool,
        needsNewInstanceForProfile: Bool
    ) {
        let spec = BrowserDiscovery.spec(for: bundleID)
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            var openArgs: [String] = []
            if openInBackground {
                openArgs.append("-g")
            }
            // For Chromium browsers, `-n` ensures `--profile-directory` / `--incognito` flags
            // are forwarded to the running browser process instead of being ignored by LaunchServices.
            if needsNewInstanceForProfile && (spec?.family == .chromium || spec?.family == .opera) {
                openArgs.append("-n")
            }
            openArgs.append("-a")
            openArgs.append(appURL.path)
            if !args.isEmpty {
                openArgs.append("--args")
                openArgs.append(contentsOf: args)
            }
            proc.arguments = openArgs
            do {
                try proc.run()
            } catch {
                NSLog("Vane failed to launch %@ via /usr/bin/open: %@", bundleID, error.localizedDescription)
            }
        }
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
