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
                // Fallback to system default open if custom scheme or uninstalled
                NSWorkspace.shared.open(url)
                return
            }
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = !openInBackground
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)

        case .browser(let bundleID, let profileDir, let isPrivate):
            guard let appURL = browserService.appURL(for: bundleID) else {
                return
            }

            let needsCLIArgs = (profileDir != nil && !profileDir!.isEmpty) || isPrivate || forceNewWindow
            if !needsCLIArgs {
                let cfg = NSWorkspace.OpenConfiguration()
                cfg.activates = !openInBackground
                NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: cfg)
                return
            }

            let cliArgs = BrowserDiscovery.launchArguments(
                for: destination,
                url: url,
                forceNewWindow: forceNewWindow
            )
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
            try? proc.run()
        }
    }

    private func runAppleShortcut(name: String, url: URL, sourceAppBundleID: String?) {
        DispatchQueue.global(qos: .userInitiated).async {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            proc.arguments = ["run", name]
            let payload: [String: String] = [
                "url": url.absoluteString,
                "sourceApp": sourceAppBundleID ?? ""
            ]
            if let data = try? JSONSerialization.data(withJSONObject: payload) {
                let pipe = Pipe()
                proc.standardInput = pipe
                try? proc.run()
                pipe.fileHandleForWriting.write(data)
                try? pipe.fileHandleForWriting.close()
            } else {
                try? proc.run()
            }
        }
    }
}
