import Foundation

// MARK: - Destination

public enum Destination: Codable, Hashable, Sendable {
    case prompt
    case browser(bundleID: String, profileDirectory: String? = nil, isPrivate: Bool = false)
    case app(bundleID: String)
    case shortcut(name: String)
    case copyURL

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
        case (.prompt, .prompt), (.copyURL, .copyURL):
            return true
        case (.shortcut(let a), .shortcut(let b)):
            return a == b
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
        case .copyURL:
            hasher.combine(1)
        case .shortcut(let name):
            hasher.combine(2)
            hasher.combine(name)
        case .app(let bundleID):
            hasher.combine(3)
            hasher.combine(bundleID)
        case .browser(let bundleID, let profile, let isPrivate):
            hasher.combine(4)
            hasher.combine(bundleID)
            hasher.combine(Self.normalizedProfile(profile))
            hasher.combine(isPrivate)
        }
    }

    private enum CodingKeys: String, CodingKey {
        case prompt, browser, app, shortcut, copyURL
    }

    private enum BrowserCodingKeys: String, CodingKey {
        case bundleID, profileDirectory, isPrivate
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if container.contains(.prompt) {
            self = .prompt
        } else if container.contains(.copyURL) {
            self = .copyURL
        } else if container.contains(.shortcut) {
            let nested = try container.nestedContainer(keyedBy: NameKey.self, forKey: .shortcut)
            self = .shortcut(name: try nested.decode(String.self, forKey: .name))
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

    private enum NameKey: String, CodingKey {
        case name
    }

    private enum BundleIDKey: String, CodingKey {
        case bundleID
    }

    public var idKey: String {
        switch self {
        case .prompt:
            return "prompt"
        case .copyURL:
            return "copyURL"
        case .shortcut(let name):
            return "shortcut:\(name)"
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
        case .prompt, .shortcut, .copyURL:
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

    public var helpText: String {
        switch self {
        case .domain:
            return "Match the domain with any or no subdomain. Comma-separate multiple domains."
        case .hostname:
            return "Match an exact hostname (e.g. docs.example.com). Comma-separate multiple hostnames."
        case .urlPrefix:
            return "Match URLs starting with this prefix (scheme and www. are stripped first)."
        case .urlContains:
            return "Match URLs containing this substring anywhere in the URL."
        case .regex:
            return "Match URLs using a regular expression."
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
    public var airDropOnly: Bool
    public var runOrder: RuleRunOrder
    public var transformEnabled: Bool
    public var transformScript: String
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
        airDropOnly: Bool = false,
        runOrder: RuleRunOrder = .beforeBuiltInApps,
        transformEnabled: Bool = false,
        transformScript: String = "",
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
        self.airDropOnly = airDropOnly
        self.runOrder = runOrder
        self.transformEnabled = transformEnabled
        self.transformScript = transformScript
        self.sampleURL = sampleURL
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, enabled, destination, urlMatchers, sourceApps
        case openInBackground, forceNewWindow, airDropOnly, runOrder
        case transformEnabled, transformScript, sampleURL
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
        self.airDropOnly = try c.decodeIfPresent(Bool.self, forKey: .airDropOnly) ?? d.airDropOnly
        self.runOrder = try c.decodeIfPresent(RuleRunOrder.self, forKey: .runOrder) ?? d.runOrder
        self.transformEnabled = try c.decodeIfPresent(Bool.self, forKey: .transformEnabled) ?? d.transformEnabled
        self.transformScript = try c.decodeIfPresent(String.self, forKey: .transformScript) ?? d.transformScript
        self.sampleURL = try c.decodeIfPresent(String.self, forKey: .sampleURL) ?? d.sampleURL
    }
}

// MARK: - Shown Browsers & Prompt

public struct ShownBrowserEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String { destination.idKey }
    public var destination: Destination
    public var visible: Bool
    public var shortcutKey: String?
    public var customName: String?

    public init(
        destination: Destination,
        visible: Bool = true,
        shortcutKey: String? = nil,
        customName: String? = nil
    ) {
        self.destination = destination
        self.visible = visible
        self.shortcutKey = shortcutKey
        self.customName = customName
    }

    private enum CodingKeys: String, CodingKey {
        case id, destination, visible, shortcutKey, customName
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.destination = try c.decode(Destination.self, forKey: .destination)
        self.visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        self.shortcutKey = try c.decodeIfPresent(String.self, forKey: .shortcutKey)
        self.customName = try c.decodeIfPresent(String.self, forKey: .customName)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(destination, forKey: .destination)
        try c.encode(visible, forKey: .visible)
        try c.encodeIfPresent(shortcutKey, forKey: .shortcutKey)
        try c.encodeIfPresent(customName, forKey: .customName)
    }
}

public enum PromptIconSize: String, Codable, CaseIterable, Sendable {
    case small
    case medium
    case large

    public var displayName: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    public var iconPoints: Double {
        switch self {
        case .small: return 32
        case .medium: return 42
        case .large: return 54
        }
    }
}

public enum MenuBarIconStyle: String, Codable, CaseIterable, Sendable {
    case arrow
    case compass
    case window
    case globe
    case bolt

    public var displayName: String {
        switch self {
        case .arrow: return "Vane (Minimal)"
        case .compass: return "Arrow"
        case .window: return "Branch"
        case .globe: return "Globe"
        case .bolt: return "Dot"
        }
    }

    public var sfSymbolName: String {
        switch self {
        case .arrow: return "location.fill"
        case .compass: return "arrow.up.right"
        case .window: return "arrow.triangle.branch"
        case .globe: return "globe"
        case .bolt: return "smallcircle.filled.circle"
        }
    }
}

public struct PromptConfig: Codable, Hashable, Sendable {
    public var iconSize: PromptIconSize
    public var showBrowserNames: Bool
    public var showURL: Bool
    public var showProfileBadge: Bool
    public var skipWhenScreenLocked: Bool

    public init(
        iconSize: PromptIconSize = .medium,
        showBrowserNames: Bool = false,
        showURL: Bool = false,
        showProfileBadge: Bool = true,
        skipWhenScreenLocked: Bool = false
    ) {
        self.iconSize = iconSize
        self.showBrowserNames = showBrowserNames
        self.showURL = showURL
        self.showProfileBadge = showProfileBadge
        self.skipWhenScreenLocked = skipWhenScreenLocked
    }

    private enum CodingKeys: String, CodingKey {
        case iconSize, showBrowserNames, showURL, showProfileBadge, skipWhenScreenLocked
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PromptConfig()
        self.iconSize = try c.decodeIfPresent(PromptIconSize.self, forKey: .iconSize) ?? d.iconSize
        self.showBrowserNames = try c.decodeIfPresent(Bool.self, forKey: .showBrowserNames) ?? d.showBrowserNames
        self.showURL = try c.decodeIfPresent(Bool.self, forKey: .showURL) ?? d.showURL
        self.showProfileBadge = try c.decodeIfPresent(Bool.self, forKey: .showProfileBadge) ?? d.showProfileBadge
        self.skipWhenScreenLocked = try c.decodeIfPresent(Bool.self, forKey: .skipWhenScreenLocked) ?? d.skipWhenScreenLocked
    }
}

public struct ExtrasConfig: Codable, Hashable, Sendable {
    public var removeTrackingOnOpen: Bool
    public var removeTrackingOnCopy: Bool
    public var stripMailtoOnCopy: Bool
    public var forceHTTPS: Bool
    public var convertMusicToSonglink: Bool

    public init(
        removeTrackingOnOpen: Bool = true,
        removeTrackingOnCopy: Bool = true,
        stripMailtoOnCopy: Bool = false,
        forceHTTPS: Bool = false,
        convertMusicToSonglink: Bool = false
    ) {
        self.removeTrackingOnOpen = removeTrackingOnOpen
        self.removeTrackingOnCopy = removeTrackingOnCopy
        self.stripMailtoOnCopy = stripMailtoOnCopy
        self.forceHTTPS = forceHTTPS
        self.convertMusicToSonglink = convertMusicToSonglink
    }

    private enum CodingKeys: String, CodingKey {
        case removeTrackingOnOpen, removeTrackingOnCopy, stripMailtoOnCopy, forceHTTPS, convertMusicToSonglink
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ExtrasConfig()
        self.removeTrackingOnOpen = try c.decodeIfPresent(Bool.self, forKey: .removeTrackingOnOpen) ?? d.removeTrackingOnOpen
        self.removeTrackingOnCopy = try c.decodeIfPresent(Bool.self, forKey: .removeTrackingOnCopy) ?? d.removeTrackingOnCopy
        self.stripMailtoOnCopy = try c.decodeIfPresent(Bool.self, forKey: .stripMailtoOnCopy) ?? d.stripMailtoOnCopy
        self.forceHTTPS = try c.decodeIfPresent(Bool.self, forKey: .forceHTTPS) ?? d.forceHTTPS
        self.convertMusicToSonglink = try c.decodeIfPresent(Bool.self, forKey: .convertMusicToSonglink) ?? d.convertMusicToSonglink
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

    private enum CodingKeys: String, CodingKey {
        case toggleMenu, openClipboardPrimary, openClipboardAlternative
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.toggleMenu = try c.decodeIfPresent(HotkeySpec.self, forKey: .toggleMenu)
        self.openClipboardPrimary = try c.decodeIfPresent(HotkeySpec.self, forKey: .openClipboardPrimary)
        self.openClipboardAlternative = try c.decodeIfPresent(HotkeySpec.self, forKey: .openClipboardAlternative)
    }
}

public struct AdvancedConfig: Codable, Hashable, Sendable {
    public var unwrapRedirectsOffline: Bool
    public var expandShortURLsOnline: Bool
    public var customShortenerDomains: [String]
    public var globalTransformEnabled: Bool
    public var globalTransformScript: String
    public var storeHistory: Bool
    public var hotkeys: GlobalHotkeysConfig

    public init(
        unwrapRedirectsOffline: Bool = true,
        expandShortURLsOnline: Bool = false,
        customShortenerDomains: [String] = [],
        globalTransformEnabled: Bool = false,
        globalTransformScript: String = "",
        storeHistory: Bool = false,
        hotkeys: GlobalHotkeysConfig = GlobalHotkeysConfig()
    ) {
        self.unwrapRedirectsOffline = unwrapRedirectsOffline
        self.expandShortURLsOnline = expandShortURLsOnline
        self.customShortenerDomains = customShortenerDomains
        self.globalTransformEnabled = globalTransformEnabled
        self.globalTransformScript = globalTransformScript
        self.storeHistory = storeHistory
        self.hotkeys = hotkeys
    }

    private enum CodingKeys: String, CodingKey {
        case unwrapRedirectsOffline, expandShortURLsOnline
        case expandRedirectsAndShortURLs // decode-only legacy key
        case customShortenerDomains, globalTransformEnabled
        case globalTransformScript, storeHistory, hotkeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AdvancedConfig()
        let legacyExpand = try c.decodeIfPresent(Bool.self, forKey: .expandRedirectsAndShortURLs)
        self.customShortenerDomains = try c.decodeIfPresent([String].self, forKey: .customShortenerDomains) ?? d.customShortenerDomains
        self.unwrapRedirectsOffline = try c.decodeIfPresent(Bool.self, forKey: .unwrapRedirectsOffline)
            ?? legacyExpand
            ?? d.unwrapRedirectsOffline
        self.expandShortURLsOnline = try c.decodeIfPresent(Bool.self, forKey: .expandShortURLsOnline)
            ?? (!self.customShortenerDomains.isEmpty ? (legacyExpand ?? false) : d.expandShortURLsOnline)
        self.globalTransformEnabled = try c.decodeIfPresent(Bool.self, forKey: .globalTransformEnabled) ?? d.globalTransformEnabled
        self.globalTransformScript = try c.decodeIfPresent(String.self, forKey: .globalTransformScript) ?? d.globalTransformScript
        self.storeHistory = try c.decodeIfPresent(Bool.self, forKey: .storeHistory) ?? d.storeHistory
        self.hotkeys = try c.decodeIfPresent(GlobalHotkeysConfig.self, forKey: .hotkeys) ?? d.hotkeys
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(unwrapRedirectsOffline, forKey: .unwrapRedirectsOffline)
        try c.encode(expandShortURLsOnline, forKey: .expandShortURLsOnline)
        try c.encode(customShortenerDomains, forKey: .customShortenerDomains)
        try c.encode(globalTransformEnabled, forKey: .globalTransformEnabled)
        try c.encode(globalTransformScript, forKey: .globalTransformScript)
        try c.encode(storeHistory, forKey: .storeHistory)
        try c.encode(hotkeys, forKey: .hotkeys)
    }
}

// MARK: - Root Config

public struct VaneConfig: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var launchAtLogin: Bool
    public var showMenuBarIcon: Bool
    public var menuBarIconStyle: MenuBarIconStyle
    public var primaryDestination: Destination
    public var alternativeDestination: Destination
    public var shownBrowsers: [ShownBrowserEntry]
    public var customAppPaths: [String]
    public var builtInAppOverrides: [String: Destination]
    public var prompt: PromptConfig
    public var rules: [RoutingRule]
    public var extras: ExtrasConfig
    public var advanced: AdvancedConfig

    public init(
        schemaVersion: Int = VaneConfig.currentSchemaVersion,
        launchAtLogin: Bool = false,
        showMenuBarIcon: Bool = true,
        menuBarIconStyle: MenuBarIconStyle = .arrow,
        primaryDestination: Destination = .prompt,
        alternativeDestination: Destination = .prompt,
        shownBrowsers: [ShownBrowserEntry] = [],
        customAppPaths: [String] = [],
        builtInAppOverrides: [String: Destination] = [:],
        prompt: PromptConfig = PromptConfig(),
        rules: [RoutingRule] = [],
        extras: ExtrasConfig = ExtrasConfig(),
        advanced: AdvancedConfig = AdvancedConfig()
    ) {
        self.schemaVersion = schemaVersion
        self.launchAtLogin = launchAtLogin
        self.showMenuBarIcon = showMenuBarIcon
        self.menuBarIconStyle = menuBarIconStyle
        self.primaryDestination = primaryDestination
        self.alternativeDestination = alternativeDestination
        self.shownBrowsers = shownBrowsers
        self.customAppPaths = customAppPaths
        self.builtInAppOverrides = builtInAppOverrides
        self.prompt = prompt
        self.rules = rules
        self.extras = extras
        self.advanced = advanced
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, launchAtLogin, showMenuBarIcon, menuBarIconStyle
        case primaryDestination, alternativeDestination, shownBrowsers, customAppPaths
        case builtInAppOverrides, prompt, rules, extras, advanced
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = VaneConfig()
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? d.schemaVersion
        self.launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? d.launchAtLogin
        self.showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? d.showMenuBarIcon
        self.menuBarIconStyle = try c.decodeIfPresent(MenuBarIconStyle.self, forKey: .menuBarIconStyle) ?? d.menuBarIconStyle
        self.primaryDestination = try c.decodeIfPresent(Destination.self, forKey: .primaryDestination) ?? d.primaryDestination
        self.alternativeDestination = try c.decodeIfPresent(Destination.self, forKey: .alternativeDestination) ?? d.alternativeDestination
        self.shownBrowsers = try c.decodeIfPresent([ShownBrowserEntry].self, forKey: .shownBrowsers) ?? d.shownBrowsers
        self.customAppPaths = try c.decodeIfPresent([String].self, forKey: .customAppPaths) ?? d.customAppPaths
        self.builtInAppOverrides = try c.decodeIfPresent([String: Destination].self, forKey: .builtInAppOverrides) ?? d.builtInAppOverrides
        self.prompt = try c.decodeIfPresent(PromptConfig.self, forKey: .prompt) ?? d.prompt
        self.rules = try c.decodeIfPresent([RoutingRule].self, forKey: .rules) ?? d.rules
        self.extras = try c.decodeIfPresent(ExtrasConfig.self, forKey: .extras) ?? d.extras
        self.advanced = try c.decodeIfPresent(AdvancedConfig.self, forKey: .advanced) ?? d.advanced
    }
}
