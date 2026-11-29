import Foundation

// MARK: - Destination

public enum Destination: Codable, Hashable, Sendable {
    case prompt
    case browser(bundleID: String, profileDirectory: String? = nil, isPrivate: Bool = false)
    case app(bundleID: String)
    case shortcut(name: String)
    case copyURL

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
            let p = profile ?? ""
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
        if case .browser(_, let prof, _) = self { return prof }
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
}

// MARK: - Shown Browsers & Prompt

public struct ShownBrowserEntry: Codable, Hashable, Identifiable, Sendable {
    public var id: String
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
        self.id = destination.idKey
        self.destination = destination
        self.visible = visible
        self.shortcutKey = shortcutKey
        self.customName = customName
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
    public var expandRedirectsAndShortURLs: Bool
    public var customShortenerDomains: [String]
    public var globalTransformEnabled: Bool
    public var globalTransformScript: String
    public var storeHistory: Bool
    public var forcePromptFromExtension: Bool
    public var hotkeys: GlobalHotkeysConfig

    public init(
        expandRedirectsAndShortURLs: Bool = true,
        customShortenerDomains: [String] = [],
        globalTransformEnabled: Bool = false,
        globalTransformScript: String = "",
        storeHistory: Bool = false,
        forcePromptFromExtension: Bool = true,
        hotkeys: GlobalHotkeysConfig = GlobalHotkeysConfig()
    ) {
        self.expandRedirectsAndShortURLs = expandRedirectsAndShortURLs
        self.customShortenerDomains = customShortenerDomains
        self.globalTransformEnabled = globalTransformEnabled
        self.globalTransformScript = globalTransformScript
        self.storeHistory = storeHistory
        self.forcePromptFromExtension = forcePromptFromExtension
        self.hotkeys = hotkeys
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
}
