import Foundation

// MARK: - Discovered Browser & Profile Models

public enum BrowserEngineFamily: String, Codable, Sendable {
    case chromium
    case gecko
    case webkit
    case opera
    case other
}

public struct BrowserProfileInfo: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(browserBundleID)::\(directory)" }
    public let browserBundleID: String
    public let directory: String
    public let displayName: String
    public let avatarPath: String?
    public let initials: String

    public init(
        browserBundleID: String,
        directory: String,
        displayName: String,
        avatarPath: String? = nil
    ) {
        self.browserBundleID = browserBundleID
        self.directory = directory
        self.displayName = displayName
        self.avatarPath = avatarPath
        let words = displayName
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        if words.count >= 2, let a = words[0].first, let b = words[1].first {
            self.initials = "\(a)\(b)".uppercased()
        } else if let firstWord = words.first {
            self.initials = String(firstWord.prefix(2)).uppercased()
        } else {
            self.initials = "?"
        }
    }
}

public struct DiscoveredBrowser: Hashable, Identifiable, Sendable {
    public var id: String { bundleID }
    public let bundleID: String
    public let name: String
    public let appURL: URL
    public let family: BrowserEngineFamily
    public let supportsProfiles: Bool
    public let supportsPrivateMode: Bool
    public let privateFlag: String?
    public let profiles: [BrowserProfileInfo]

    public init(
        bundleID: String,
        name: String,
        appURL: URL,
        family: BrowserEngineFamily,
        supportsProfiles: Bool,
        supportsPrivateMode: Bool,
        privateFlag: String?,
        profiles: [BrowserProfileInfo] = []
    ) {
        self.bundleID = bundleID
        self.name = name
        self.appURL = appURL
        self.family = family
        self.supportsProfiles = supportsProfiles
        self.supportsPrivateMode = supportsPrivateMode
        self.privateFlag = privateFlag
        self.profiles = profiles
    }
}

public struct BrowserTargetItem: Hashable, Identifiable, Sendable {
    public var id: String { destination.idKey }
    public let destination: Destination
    public let displayName: String
    public let subtitle: String?
    public let appURL: URL?
    public let profile: BrowserProfileInfo?
    public let isPrivate: Bool

    public init(
        destination: Destination,
        displayName: String,
        subtitle: String? = nil,
        appURL: URL? = nil,
        profile: BrowserProfileInfo? = nil,
        isPrivate: Bool = false
    ) {
        self.destination = destination
        self.displayName = displayName
        self.subtitle = subtitle
        self.appURL = appURL
        self.profile = profile
        self.isPrivate = isPrivate
    }
}

// MARK: - Known Browser Metadata Registry

public struct KnownBrowserSpec: Sendable {
    public let bundleID: String
    public let family: BrowserEngineFamily
    public let dataDirectoryRelativePath: String? // Relative to ~/Library/Application Support
    public let privateFlag: String?

    public init(
        bundleID: String,
        family: BrowserEngineFamily,
        dataDirectoryRelativePath: String?,
        privateFlag: String?
    ) {
        self.bundleID = bundleID
        self.family = family
        self.dataDirectoryRelativePath = dataDirectoryRelativePath
        self.privateFlag = privateFlag
    }
}

public enum BrowserDiscovery {
    public static let knownSpecs: [String: KnownBrowserSpec] = {
        let list: [KnownBrowserSpec] = [
            // Chrome family
            KnownBrowserSpec(bundleID: "com.google.Chrome", family: .chromium, dataDirectoryRelativePath: "Google/Chrome", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.google.Chrome.beta", family: .chromium, dataDirectoryRelativePath: "Google/Chrome Beta", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.google.Chrome.canary", family: .chromium, dataDirectoryRelativePath: "Google/Chrome Canary", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.google.Chrome.dev", family: .chromium, dataDirectoryRelativePath: "Google/Chrome Dev", privateFlag: "--incognito"),

            // Edge family
            KnownBrowserSpec(bundleID: "com.microsoft.edgemac", family: .chromium, dataDirectoryRelativePath: "Microsoft Edge", privateFlag: "--inprivate"),
            KnownBrowserSpec(bundleID: "com.microsoft.edgemac.Beta", family: .chromium, dataDirectoryRelativePath: "Microsoft Edge Beta", privateFlag: "--inprivate"),
            KnownBrowserSpec(bundleID: "com.microsoft.edgemac.Canary", family: .chromium, dataDirectoryRelativePath: "Microsoft Edge Canary", privateFlag: "--inprivate"),
            KnownBrowserSpec(bundleID: "com.microsoft.edgemac.Dev", family: .chromium, dataDirectoryRelativePath: "Microsoft Edge Dev", privateFlag: "--inprivate"),

            // Brave family
            KnownBrowserSpec(bundleID: "com.brave.Browser", family: .chromium, dataDirectoryRelativePath: "BraveSoftware/Brave-Browser", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.brave.Browser.beta", family: .chromium, dataDirectoryRelativePath: "BraveSoftware/Brave-Browser-Beta", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.brave.Browser.nightly", family: .chromium, dataDirectoryRelativePath: "BraveSoftware/Brave-Browser-Nightly", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.brave.Browser.origin", family: .chromium, dataDirectoryRelativePath: "BraveSoftware/Brave-Browser-Origin", privateFlag: "--incognito"),

            // Vivaldi / Chromium / Helium / Comet / Thorium / Wavebox
            KnownBrowserSpec(bundleID: "com.vivaldi.Vivaldi", family: .chromium, dataDirectoryRelativePath: "Vivaldi", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.vivaldi.Vivaldi.snapshot", family: .chromium, dataDirectoryRelativePath: "Vivaldi Snapshot", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "org.chromium.Chromium", family: .chromium, dataDirectoryRelativePath: "Chromium", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "net.imput.helium", family: .chromium, dataDirectoryRelativePath: "net.imput.helium", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "ai.perplexity.comet", family: .chromium, dataDirectoryRelativePath: "Comet", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "org.thorium.Thorium", family: .chromium, dataDirectoryRelativePath: "Thorium", privateFlag: "--incognito"),
            KnownBrowserSpec(bundleID: "com.bookry.wavebox", family: .chromium, dataDirectoryRelativePath: "WaveboxApp", privateFlag: "--incognito"),

            // Opera (private supported, profiles not)
            KnownBrowserSpec(bundleID: "com.operasoftware.Opera", family: .opera, dataDirectoryRelativePath: nil, privateFlag: "--private"),
            KnownBrowserSpec(bundleID: "com.operasoftware.OperaNext", family: .opera, dataDirectoryRelativePath: nil, privateFlag: "--private"),
            KnownBrowserSpec(bundleID: "com.operasoftware.OperaDeveloper", family: .opera, dataDirectoryRelativePath: nil, privateFlag: "--private"),
            KnownBrowserSpec(bundleID: "com.operasoftware.OperaGX", family: .opera, dataDirectoryRelativePath: nil, privateFlag: "--private"),

            // Firefox & Gecko family
            KnownBrowserSpec(bundleID: "org.mozilla.firefox", family: .gecko, dataDirectoryRelativePath: "Firefox", privateFlag: "-private-window"),
            KnownBrowserSpec(bundleID: "org.mozilla.nightly", family: .gecko, dataDirectoryRelativePath: "Firefox", privateFlag: "-private-window"),
            KnownBrowserSpec(bundleID: "org.mozilla.firefoxdeveloperedition", family: .gecko, dataDirectoryRelativePath: "Firefox", privateFlag: "-private-window"),
            KnownBrowserSpec(bundleID: "app.zen-browser.zen", family: .gecko, dataDirectoryRelativePath: "zen", privateFlag: "-private-window"),
            KnownBrowserSpec(bundleID: "org.mozilla.librewolf", family: .gecko, dataDirectoryRelativePath: "LibreWolf", privateFlag: "-private-window"),

            // WebKit / Safari
            KnownBrowserSpec(bundleID: "com.apple.Safari", family: .webkit, dataDirectoryRelativePath: nil, privateFlag: nil),
            KnownBrowserSpec(bundleID: "com.apple.SafariTechnologyPreview", family: .webkit, dataDirectoryRelativePath: nil, privateFlag: nil),
            KnownBrowserSpec(bundleID: "com.kagi.kagimacOS", family: .webkit, dataDirectoryRelativePath: nil, privateFlag: nil),
            KnownBrowserSpec(bundleID: "company.thebrowser.Browser", family: .other, dataDirectoryRelativePath: nil, privateFlag: nil),
            KnownBrowserSpec(bundleID: "company.thebrowser.dia", family: .other, dataDirectoryRelativePath: nil, privateFlag: nil)
        ]
        var dict: [String: KnownBrowserSpec] = [:]
        for item in list {
            dict[item.bundleID.lowercased()] = item
        }
        return dict
    }()

    public static func spec(for bundleID: String) -> KnownBrowserSpec? {
        knownSpecs[bundleID.lowercased()]
    }

    // MARK: - Pure Testable Profile Parsers

    /// Parses Chromium's `Local State` JSON (`profile.info_cache`) into profile descriptors.
    public static func parseChromiumLocalState(
        data: Data,
        browserBundleID: String,
        browserDataDir: URL? = nil
    ) -> [BrowserProfileInfo] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profileDict = root["profile"] as? [String: Any],
              let infoCache = profileDict["info_cache"] as? [String: [String: Any]] else {
            return []
        }

        var profiles: [BrowserProfileInfo] = []
        for (directory, meta) in infoCache {
            // Skip ephemeral / guest / system profiles
            if directory == "Guest Profile" || directory == "System Profile" { continue }
            let name = (meta["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let gaiaName = (meta["gaia_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (name?.isEmpty == false ? name! : (gaiaName?.isEmpty == false ? gaiaName! : directory))

            var avatarPath: String?
            if let baseDir = browserDataDir {
                if let fileName = meta["gaia_picture_file_name"] as? String, !fileName.isEmpty {
                    let candidate = baseDir.appendingPathComponent(directory).appendingPathComponent(fileName)
                    if FileManager.default.fileExists(atPath: candidate.path) {
                        avatarPath = candidate.path
                    }
                }
            }

            profiles.append(BrowserProfileInfo(
                browserBundleID: browserBundleID,
                directory: directory,
                displayName: displayName,
                avatarPath: avatarPath
            ))
        }

        return profiles.sorted { lhs, rhs in
            if lhs.directory == "Default" { return true }
            if rhs.directory == "Default" { return false }
            return lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
        }
    }

    /// Parses Firefox / Zen / LibreWolf `profiles.ini` into profile descriptors.
    public static func parseFirefoxProfilesIni(
        contents: String,
        browserBundleID: String
    ) -> [BrowserProfileInfo] {
        var profiles: [BrowserProfileInfo] = []
        var seenDirectories = Set<String>()
        var currentSection: String?
        var currentName: String?

        func isProfileSection(_ section: String) -> Bool {
            guard section.hasPrefix("Profile") else { return false }
            let suffix = section.dropFirst(7)
            return !suffix.isEmpty && suffix.allSatisfy { $0.isASCII && $0.isNumber }
        }

        func flush() {
            guard let sec = currentSection, isProfileSection(sec),
                  let name = currentName?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.isEmpty else {
                return
            }
            let dedupeKey = name.lowercased()
            guard !seenDirectories.contains(dedupeKey) else { return }
            seenDirectories.insert(dedupeKey)
            profiles.append(BrowserProfileInfo(
                browserBundleID: browserBundleID,
                directory: name,
                displayName: name,
                avatarPath: nil
            ))
        }

        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]") {
                flush()
                currentSection = String(line.dropFirst().dropLast())
                currentName = nil
            } else if let eq = line.firstIndex(of: "=") {
                let key = line[..<eq].trimmingCharacters(in: .whitespaces)
                let val = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                if key == "Name" {
                    currentName = val
                }
            }
        }
        flush()

        return profiles.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
    }

    // MARK: - Disk Profile Discovery

    public static func discoverProfiles(for bundleID: String, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [BrowserProfileInfo] {
        guard let spec = spec(for: bundleID),
              let rel = spec.dataDirectoryRelativePath else {
            return []
        }

        let appSupport = homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        let baseDir = appSupport.appendingPathComponent(rel, isDirectory: true)

        switch spec.family {
        case .chromium:
            let localStateURL = baseDir.appendingPathComponent("Local State")
            guard let data = try? Data(contentsOf: localStateURL) else { return [] }
            let profiles = parseChromiumLocalState(data: data, browserBundleID: bundleID, browserDataDir: baseDir)
            // Only expose profile entries when user has 2+ profiles (or keep them available when requested)
            return profiles
        case .gecko:
            let iniURL = baseDir.appendingPathComponent("profiles.ini")
            guard let contents = try? String(contentsOf: iniURL, encoding: .utf8) else { return [] }
            return parseFirefoxProfilesIni(contents: contents, browserBundleID: bundleID)
        default:
            return []
        }
    }

    // MARK: - Launch Validation & Arguments Builder

    public static func isValidProfileDirectory(_ profile: String) -> Bool {
        guard !profile.isEmpty,
              !profile.hasPrefix("-"),
              !profile.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            return false
        }
        return true
    }

    public static func isValidLaunchURL(_ url: URL) -> Bool {
        let raw = url.absoluteString
        guard !raw.isEmpty,
              !raw.hasPrefix("-"),
              !raw.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty,
              !host.hasPrefix("-") else {
            return false
        }
        return true
    }

    public static func launchArguments(
        for destination: Destination,
        url: URL? = nil,
        forceNewWindow: Bool = false
    ) -> [String] {
        if let url, !isValidLaunchURL(url) {
            return []
        }

        guard case .browser(let bundleID, let profileDir, let isPrivate) = destination else {
            return url.map { [$0.absoluteString] } ?? []
        }

        let spec = Self.spec(for: bundleID)
        var args: [String] = []

        if let prof = profileDir, !prof.isEmpty {
            guard isValidProfileDirectory(prof) else {
                return []
            }
            switch spec?.family {
            case .chromium:
                args.append("--profile-directory=\(prof)")
            case .gecko:
                args.append("-P")
                args.append(prof)
            default:
                break
            }
        }

        if isPrivate, let flag = spec?.privateFlag {
            args.append(flag)
        } else if forceNewWindow {
            switch spec?.family {
            case .chromium, .opera:
                args.append("--new-window")
            case .gecko:
                args.append("-new-window")
            default:
                break
            }
        }

        if let url {
            // Prevent positional URL from ever being parsed as a CLI flag.
            // Note: Gecko's `-private-window` / `-new-window` expect the URL as their
            // immediate parameter (`handleFlagWithParam`), so inserting `--` breaks them;
            // `isValidLaunchURL` already enforces http(s) and rejects leading `-`.
            if spec?.family == .chromium || spec?.family == .opera {
                args.append("--")
            }
            args.append(url.absoluteString)
        }
        return args
    }

    /// Expands discovered browsers into selectable BrowserTargetItems (main browser + profiles + private targets).
    public static func buildCatalog(from browsers: [DiscoveredBrowser], customApps: [(bundleID: String, name: String, url: URL)] = []) -> [BrowserTargetItem] {
        var items: [BrowserTargetItem] = []

        for browser in browsers {
            // Main browser entry
            items.append(BrowserTargetItem(
                destination: .browser(bundleID: browser.bundleID, profileDirectory: nil, isPrivate: false),
                displayName: browser.name,
                subtitle: nil,
                appURL: browser.appURL,
                profile: nil,
                isPrivate: false
            ))

            // Profile entries (if browser supports profiles and has multiple profiles)
            if browser.supportsProfiles && browser.profiles.count > 1 {
                for profile in browser.profiles {
                    items.append(BrowserTargetItem(
                        destination: .browser(bundleID: browser.bundleID, profileDirectory: profile.directory, isPrivate: false),
                        displayName: "\(browser.name) (\(profile.displayName))",
                        subtitle: profile.displayName,
                        appURL: browser.appURL,
                        profile: profile,
                        isPrivate: false
                    ))
                }
            }

            // Private browsing destination
            if browser.supportsPrivateMode {
                items.append(BrowserTargetItem(
                    destination: .browser(bundleID: browser.bundleID, profileDirectory: nil, isPrivate: true),
                    displayName: "\(browser.name) (Private)",
                    subtitle: "Private",
                    appURL: browser.appURL,
                    profile: nil,
                    isPrivate: true
                ))
            }
        }

        for custom in customApps {
            items.append(BrowserTargetItem(
                destination: .app(bundleID: custom.bundleID),
                displayName: custom.name,
                subtitle: "App",
                appURL: custom.url,
                profile: nil,
                isPrivate: false
            ))
        }

        return items
    }
}
