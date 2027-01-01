import Foundation

// MARK: - Destination

public enum Destination: Codable, Hashable, Sendable {
    case prompt
    case browser(bundleID: String, profileDirectory: String? = nil, isPrivate: Bool = false)
    case app(bundleID: String)

    private static func normalizedProfile(_ profile: String?) -> String? {
        guard let profile, !profile.isEmpty else { return nil }
        return profile
    }

    private static func encodeProfileKeyComponent(_ profile: String) -> String {
        profile
            .replacingOccurrences(of: "%", with: "%25")
            .replacingOccurrences(of: ":", with: "%3A")
    }

    public static func == (lhs: Destination, rhs: Destination) -> Bool {
        switch (lhs, rhs) {
        case (.prompt, .prompt):
            return true
        case (.app(let a), .app(let b)):
            return a == b
        case (.browser(let b1, let p1, let priv1), .browser(let b2, let p2, let priv2)):
            return b1 == b2 && normalizedProfile(p1) == normalizedProfile(p2) && priv1 == priv2
        default:
            return false
        }
    }

    public func hash(into hasher: inout Hasher) {
        switch self {
        case .prompt:
            hasher.combine(0)
        case .app(let bundleID):
            hasher.combine(1)
            hasher.combine(bundleID)
        case .browser(let bundleID, let profile, let isPrivate):
            hasher.combine(2)
            hasher.combine(bundleID)
            hasher.combine(Self.normalizedProfile(profile))
            hasher.combine(isPrivate)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case prompt, browser, app
    }

    private enum BrowserCodingKeys: String, CodingKey {
        case bundleID, profileDirectory, isPrivate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.prompt) {
            self = .prompt
        } else if container.contains(.app) {
            let nested = try container.nestedContainer(keyedBy: BundleIDKey.self, forKey: .app)
            self = .app(bundleID: try nested.decode(String.self, forKey: .bundleID))
        } else if container.contains(.browser) {
            let nested = try container.nestedContainer(keyedBy: BrowserCodingKeys.self, forKey: .browser)
            let bundleID = try nested.decode(String.self, forKey: .bundleID)
            let rawProfile = try nested.decodeIfPresent(String.self, forKey: .profileDirectory)
            let isPrivate = try nested.decodeIfPresent(Bool.self, forKey: .isPrivate) ?? false
            self = .browser(bundleID: bundleID, profileDirectory: Self.normalizedProfile(rawProfile), isPrivate: isPrivate)
        } else {
            throw DecodingError.dataCorrupted(
                DecodingError.Context(codingPath: decoder.codingPath, debugDescription: "Unknown Destination variant")
            )
        }
    }

    private enum BundleIDKey: String, CodingKey {
        case bundleID
    }

    public var idKey: String {
        switch self {
        case .prompt:
            return "prompt"
        case .app(let bundleID):
            return "app:\(bundleID)"
        case .browser(let bundleID, let profile, let isPrivate):
            let p = Self.normalizedProfile(profile).map(Self.encodeProfileKeyComponent) ?? ""
            let priv = isPrivate ? ":private" : ""
            return "browser:\(bundleID):\(p)\(priv)"
        }
    }

    public var targetBundleID: String? {
        switch self {
        case .browser(let bundleID, _, _), .app(let bundleID):
            return bundleID
        case .prompt:
            return nil
        }
    }

    public var isPrivate: Bool {
        if case .browser(_, _, let priv) = self { return priv }
        return false
    }

    public var profileDirectory: String? {
        if case .browser(_, let prof, _) = self { return Self.normalizedProfile(prof) }
        return nil
    }
}

// MARK: - URL Matchers & Rules

public enum URLMatcherKind: String, Codable, CaseIterable, Sendable {
    case domain
    case hostname
    case urlPrefix
    case urlContains
    case regex

    public var displayName: String {
        switch self {
        case .domain: return "Domain"
        case .hostname: return "Hostname (Domain and Subdomain)"
        case .urlPrefix: return "URL Prefix"
        case .urlContains: return "URL Contains"
        case .regex: return "Regular Expression"
        }
    }
}

public struct URLMatcher: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var kind: URLMatcherKind
    public var pattern: String

    public init(id: UUID = UUID(), kind: URLMatcherKind = .domain, pattern: String = "") {
        self.id = id
        self.kind = kind
        self.pattern = pattern
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, pattern
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.kind = try c.decodeIfPresent(URLMatcherKind.self, forKey: .kind) ?? .domain
        self.pattern = try c.decodeIfPresent(String.self, forKey: .pattern) ?? ""
    }
}

public enum RuleRunOrder: String, Codable, CaseIterable, Sendable {
    case beforeBuiltInApps
    case afterBuiltInApps

    public var displayName: String {
        switch self {
        case .beforeBuiltInApps: return "before built-in rules"
        case .afterBuiltInApps: return "after built-in rules"
        }
    }
}

public struct RoutingRule: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var destination: Destination
    public var urlMatchers: [URLMatcher]
    public var sourceApps: [String]
    public var openInBackground: Bool
    public var forceNewWindow: Bool
    public var runOrder: RuleRunOrder
    public var sampleURL: String

    public init(
        id: UUID = UUID(),
        name: String = "",
        enabled: Bool = true,
        destination: Destination = .prompt,
        urlMatchers: [URLMatcher] = [],
        sourceApps: [String] = [],
        openInBackground: Bool = false,
        forceNewWindow: Bool = false,
        runOrder: RuleRunOrder = .beforeBuiltInApps,
        sampleURL: String = "https://apple.com/mac"
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.destination = destination
        self.urlMatchers = urlMatchers
        self.sourceApps = sourceApps
        self.openInBackground = openInBackground
        self.forceNewWindow = forceNewWindow
        self.runOrder = runOrder
        self.sampleURL = sampleURL
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, destination, urlMatchers, sourceApps
        case openInBackground, forceNewWindow, runOrder
        case sampleURL
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RoutingRule()
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        self.destination = try c.decodeIfPresent(Destination.self, forKey: .destination) ?? d.destination
        self.urlMatchers = try c.decodeIfPresent([URLMatcher].self, forKey: .urlMatchers) ?? d.urlMatchers
        self.sourceApps = try c.decodeIfPresent([String].self, forKey: .sourceApps) ?? d.sourceApps
        self.openInBackground = try c.decodeIfPresent(Bool.self, forKey: .openInBackground) ?? d.openInBackground
        self.forceNewWindow = try c.decodeIfPresent(Bool.self, forKey: .forceNewWindow) ?? d.forceNewWindow
        self.runOrder = try c.decodeIfPresent(RuleRunOrder.self, forKey: .runOrder) ?? d.runOrder
        self.sampleURL = try c.decodeIfPresent(String.self, forKey: .sampleURL) ?? d.sampleURL
    }
}

// MARK: - Shown Browsers & Prompt

public struct ShownBrowserEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String { destination.idKey }
    public var destination: Destination
    public var visible: Bool
    public var shortcutKey: String?

    public init(
        destination: Destination,
        visible: Bool = true,
        shortcutKey: String? = nil
    ) {
        self.destination = destination
        self.visible = visible
        self.shortcutKey = shortcutKey
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.destination = try c.decode(Destination.self, forKey: .destination)
        self.visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        self.shortcutKey = try c.decodeIfPresent(String.self, forKey: .shortcutKey)
    }
}

public struct PromptConfig: Codable, Hashable, Sendable {
    public var showBrowserNames: Bool
    public var showURL: Bool
    public var showProfileBadge: Bool
    public var skipWhenScreenLocked: Bool

    public init(
        showBrowserNames: Bool = true,
        showURL: Bool = false,
        showProfileBadge: Bool = true,
        skipWhenScreenLocked: Bool = false
    ) {
        self.showBrowserNames = showBrowserNames
        self.showURL = showURL
        self.showProfileBadge = showProfileBadge
        self.skipWhenScreenLocked = skipWhenScreenLocked
    }

    private enum CodingKeys: String, CodingKey {
        case showBrowserNames, showURL, showProfileBadge, skipWhenScreenLocked
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PromptConfig()
        self.showBrowserNames = try c.decodeIfPresent(Bool.self, forKey: .showBrowserNames) ?? d.showBrowserNames
        self.showURL = try c.decodeIfPresent(Bool.self, forKey: .showURL) ?? d.showURL
        self.showProfileBadge = try c.decodeIfPresent(Bool.self, forKey: .showProfileBadge) ?? d.showProfileBadge
        self.skipWhenScreenLocked = try c.decodeIfPresent(Bool.self, forKey: .skipWhenScreenLocked) ?? d.skipWhenScreenLocked
    }
}

public struct HotkeySpec: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var carbonModifiers: UInt32
    public var displayString: String

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayString: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayString = displayString
    }
}

public struct GlobalHotkeysConfig: Codable, Hashable, Sendable {
    public var toggleMenu: HotkeySpec?
    public var openClipboardPrimary: HotkeySpec?
    public var openClipboardAlternative: HotkeySpec?

    public init(
        toggleMenu: HotkeySpec? = nil,
        openClipboardPrimary: HotkeySpec? = nil,
        openClipboardAlternative: HotkeySpec? = nil
    ) {
        self.toggleMenu = toggleMenu
        self.openClipboardPrimary = openClipboardPrimary
        self.openClipboardAlternative = openClipboardAlternative
    }
}

public struct AdvancedConfig: Codable, Hashable, Sendable {
    public var removeTrackingParameters: Bool
    public var unwrapRedirectsOffline: Bool
    public var expandShortURLsOnline: Bool
    public var customShortenerDomains: [String]
    public var hotkeys: GlobalHotkeysConfig

    public init(
        removeTrackingParameters: Bool = true,
        unwrapRedirectsOffline: Bool = true,
        expandShortURLsOnline: Bool = false,
        customShortenerDomains: [String] = [],
        hotkeys: GlobalHotkeysConfig = GlobalHotkeysConfig()
    ) {
        self.removeTrackingParameters = removeTrackingParameters
        self.unwrapRedirectsOffline = unwrapRedirectsOffline
        self.expandShortURLsOnline = expandShortURLsOnline
        self.customShortenerDomains = customShortenerDomains
        self.hotkeys = hotkeys
    }

    private enum CodingKeys: String, CodingKey {
        case removeTrackingParameters, unwrapRedirectsOffline, expandShortURLsOnline, customShortenerDomains, hotkeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AdvancedConfig()
        self.removeTrackingParameters = try c.decodeIfPresent(Bool.self, forKey: .removeTrackingParameters) ?? d.removeTrackingParameters
        self.unwrapRedirectsOffline = try c.decodeIfPresent(Bool.self, forKey: .unwrapRedirectsOffline) ?? d.unwrapRedirectsOffline
        self.expandShortURLsOnline = try c.decodeIfPresent(Bool.self, forKey: .expandShortURLsOnline) ?? d.expandShortURLsOnline
        self.customShortenerDomains = try c.decodeIfPresent([String].self, forKey: .customShortenerDomains) ?? d.customShortenerDomains
        self.hotkeys = try c.decodeIfPresent(GlobalHotkeysConfig.self, forKey: .hotkeys) ?? d.hotkeys
    }
}

// MARK: - Root Config

public struct VaneConfig: Codable, Hashable, Sendable {
    public var launchAtLogin: Bool
    public var showMenuBarIcon: Bool
    public var primaryDestination: Destination
    public var alternativeDestination: Destination
    public var shownBrowsers: [ShownBrowserEntry]
    public var customAppPaths: [String]
    public var builtInAppOverrides: [String: Destination]
    public var prompt: PromptConfig
    public var rules: [RoutingRule]
    public var advanced: AdvancedConfig

    public init(
        launchAtLogin: Bool = false,
        showMenuBarIcon: Bool = true,
        primaryDestination: Destination = .prompt,
        alternativeDestination: Destination = .prompt,
        shownBrowsers: [ShownBrowserEntry] = [],
        customAppPaths: [String] = [],
        builtInAppOverrides: [String: Destination] = [:],
        prompt: PromptConfig = PromptConfig(),
        rules: [RoutingRule] = [],
        advanced: AdvancedConfig = AdvancedConfig()
    ) {
        self.launchAtLogin = launchAtLogin
        self.showMenuBarIcon = showMenuBarIcon
        self.primaryDestination = primaryDestination
        self.alternativeDestination = alternativeDestination
        self.shownBrowsers = shownBrowsers
        self.customAppPaths = customAppPaths
        self.builtInAppOverrides = builtInAppOverrides
        self.prompt = prompt
        self.rules = rules
        self.advanced = advanced
    }

    private enum CodingKeys: String, CodingKey {
        case launchAtLogin, showMenuBarIcon
        case primaryDestination, alternativeDestination, shownBrowsers, customAppPaths
        case builtInAppOverrides, prompt, rules, advanced
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VaneConfig()
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? d.showMenuBarIcon
        self.primaryDestination = try c.decodeIfPresent(Destination.self, forKey: .primaryDestination) ?? d.primaryDestination
        self.alternativeDestination = try c.decodeIfPresent(Destination.self, forKey: .alternativeDestination) ?? d.alternativeDestination
        self.shownBrowsers = try c.decodeIfPresent([ShownBrowserEntry].self, forKey: .shownBrowsers) ?? d.shownBrowsers
        self.customAppPaths = try c.decodeIfPresent([String].self, forKey: .customAppPaths) ?? d.customAppPaths
        self.builtInAppOverrides = try c.decodeIfPresent([String: Destination].self, forKey: .builtInAppOverrides) ?? d.builtInAppOverrides
        self.prompt = try c.decodeIfPresent(PromptConfig.self, forKey: .prompt) ?? d.prompt
        self.rules = try c.decodeIfPresent([RoutingRule].self, forKey: .rules) ?? d.rules
        self.advanced = try c.decodeIfPresent(AdvancedConfig.self, forKey: .advanced) ?? d.advanced
    }
}
