import Foundation

public struct BuiltInAppDefinition: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let candidateBundleIDs: [String]
    public let matchDomains: [String]
    public let excludedPathPrefixes: [String]
    public let requiredPathPrefixes: [String]
    public let prefersChromiumBrowser: Bool

    public init(
        id: String,
        name: String,
        candidateBundleIDs: [String],
        matchDomains: [String],
        excludedPathPrefixes: [String] = [],
        requiredPathPrefixes: [String] = [],
        prefersChromiumBrowser: Bool = false
    ) {
        self.id = id
        self.name = name
        self.candidateBundleIDs = candidateBundleIDs
        self.matchDomains = matchDomains
        self.excludedPathPrefixes = excludedPathPrefixes
        self.requiredPathPrefixes = requiredPathPrefixes
        self.prefersChromiumBrowser = prefersChromiumBrowser
    }

    public func matches(url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let normalizedHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let hostMatched = matchDomains.contains { domain in
            normalizedHost == domain || normalizedHost.hasSuffix("." + domain)
        }
        guard hostMatched else { return false }

        let path = url.path.lowercased()
        if !requiredPathPrefixes.isEmpty {
            let hasRequired = requiredPathPrefixes.contains { path.hasPrefix($0) }
            if !hasRequired { return false }
        }
        for excluded in excludedPathPrefixes {
            if path.hasPrefix(excluded) { return false }
        }
        return true
    }
}

public enum BuiltInAppsRegistry {
    /// All 29 built-in web-to-desktop services matching full macOS browser-picker parity.
    public static let all: [BuiltInAppDefinition] = [
        BuiltInAppDefinition(
            id: "airtable",
            name: "Airtable",
            candidateBundleIDs: ["com.airtable.airtable"],
            matchDomains: ["airtable.com"]
        ),
        BuiltInAppDefinition(
            id: "amazon-chime",
            name: "Amazon Chime",
            candidateBundleIDs: ["com.amazon.Amazon-Chime"],
            matchDomains: ["chime.aws"]
        ),
        BuiltInAppDefinition(
            id: "app-store",
            name: "App Store",
            candidateBundleIDs: ["com.apple.AppStore"],
            matchDomains: ["apps.apple.com", "itunes.apple.com"]
        ),
        BuiltInAppDefinition(
            id: "apple-music",
            name: "Apple Music",
            candidateBundleIDs: ["com.apple.Music"],
            matchDomains: ["music.apple.com"]
        ),
        BuiltInAppDefinition(
            id: "around",
            name: "Around",
            candidateBundleIDs: ["co.teamport.around"],
            matchDomains: ["meet.around.co", "around.co"]
        ),
        BuiltInAppDefinition(
            id: "asana",
            name: "Asana",
            candidateBundleIDs: ["com.electron.asana"],
            matchDomains: ["app.asana.com"]
        ),
        BuiltInAppDefinition(
            id: "claude",
            name: "Claude",
            candidateBundleIDs: ["com.anthropic.claudefordesktop"],
            matchDomains: ["claude.ai"],
            excludedPathPrefixes: ["/login", "/oauth", "/settings/billing"]
        ),
        BuiltInAppDefinition(
            id: "clickup",
            name: "ClickUp",
            candidateBundleIDs: ["com.clickup.desktop-app"],
            matchDomains: ["app.clickup.com"]
        ),
        BuiltInAppDefinition(
            id: "discord",
            name: "Discord",
            candidateBundleIDs: ["com.hnc.Discord", "com.hnc.DiscordPTB", "com.hnc.DiscordCanary"],
            matchDomains: ["discord.com", "discord.gg", "discordapp.com"],
            excludedPathPrefixes: ["/login", "/register", "/oauth2", "/developers"]
        ),
        BuiltInAppDefinition(
            id: "figma",
            name: "Figma",
            candidateBundleIDs: ["com.figma.Desktop", "com.figma.DesktopBeta"],
            matchDomains: ["figma.com"],
            excludedPathPrefixes: ["/login", "/signup", "/oauth", "/pricing", "/community"],
            requiredPathPrefixes: ["/file/", "/design/", "/proto/", "/board/", "/slides/", "/deck/", "/make/"]
        ),
        BuiltInAppDefinition(
            id: "front",
            name: "Front",
            candidateBundleIDs: ["com.frontapp.Front"],
            matchDomains: ["app.frontapp.com"]
        ),
        BuiltInAppDefinition(
            id: "google-meet",
            name: "Google Meet",
            candidateBundleIDs: [],
            matchDomains: ["meet.google.com"],
            prefersChromiumBrowser: true
        ),
        BuiltInAppDefinition(
            id: "jitsi-meet",
            name: "Jitsi Meet",
            candidateBundleIDs: ["org.jitsi.jitsi-meet"],
            matchDomains: ["meet.jit.si"]
        ),
        BuiltInAppDefinition(
            id: "linear",
            name: "Linear",
            candidateBundleIDs: ["com.linear"],
            matchDomains: ["linear.app"],
            excludedPathPrefixes: ["/login", "/signup", "/docs", "/changelog", "/pricing"]
        ),
        BuiltInAppDefinition(
            id: "mastodon",
            name: "Mastodon",
            candidateBundleIDs: ["com.tapbots.Ivory", "app.icecubes.IceCubesApp", "org.joinmastodon.app"],
            matchDomains: ["mastodon.social", "mastodon.online", "hachyderm.io", "infosec.exchange"]
        ),
        BuiltInAppDefinition(
            id: "microsoft-teams",
            name: "Microsoft Teams",
            candidateBundleIDs: ["com.microsoft.teams2", "com.microsoft.teams"],
            matchDomains: ["teams.microsoft.com", "teams.live.com"]
        ),
        BuiltInAppDefinition(
            id: "miro",
            name: "Miro",
            candidateBundleIDs: ["com.electron.realtimeboard"],
            matchDomains: ["miro.com"],
            requiredPathPrefixes: ["/app/board/"]
        ),
        BuiltInAppDefinition(
            id: "notion",
            name: "Notion",
            candidateBundleIDs: ["notion.id"],
            matchDomains: ["notion.so", "notion.site"],
            excludedPathPrefixes: ["/login", "/signup", "/pricing", "/product"]
        ),
        BuiltInAppDefinition(
            id: "pop",
            name: "Pop",
            candidateBundleIDs: ["com.pop.pop.app"],
            matchDomains: ["pop.com"]
        ),
        BuiltInAppDefinition(
            id: "reddit",
            name: "Reddit",
            candidateBundleIDs: [],
            matchDomains: ["reddit.com", "old.reddit.com", "redd.it"]
        ),
        BuiltInAppDefinition(
            id: "slite",
            name: "Slite",
            candidateBundleIDs: ["com.slite.desktop"],
            matchDomains: ["slite.com"]
        ),
        BuiltInAppDefinition(
            id: "spotify",
            name: "Spotify",
            candidateBundleIDs: ["com.spotify.client"],
            matchDomains: ["open.spotify.com", "play.spotify.com"]
        ),
        BuiltInAppDefinition(
            id: "tidal",
            name: "TIDAL",
            candidateBundleIDs: ["com.tidal.desktop"],
            matchDomains: ["listen.tidal.com", "tidal.com"]
        ),
        BuiltInAppDefinition(
            id: "telegram",
            name: "Telegram",
            candidateBundleIDs: ["ru.keepcoder.Telegram", "org.telegram.desktop"],
            matchDomains: ["t.me", "telegram.me", "web.telegram.org"]
        ),
        BuiltInAppDefinition(
            id: "trello",
            name: "Trello",
            candidateBundleIDs: ["com.atlassian.trello"],
            matchDomains: ["trello.com"],
            requiredPathPrefixes: ["/b/", "/c/"]
        ),
        BuiltInAppDefinition(
            id: "x-twitter",
            name: "X (Twitter)",
            candidateBundleIDs: ["maccatalyst.com.atebits.Tweetie2"],
            matchDomains: ["x.com", "twitter.com"]
        ),
        BuiltInAppDefinition(
            id: "youtube",
            name: "YouTube",
            candidateBundleIDs: [],
            matchDomains: ["youtube.com", "youtu.be", "m.youtube.com"]
        ),
        BuiltInAppDefinition(
            id: "zeplin",
            name: "Zeplin",
            candidateBundleIDs: ["io.zeplin.osx"],
            matchDomains: ["app.zeplin.io", "zpl.io"]
        ),
        BuiltInAppDefinition(
            id: "zoom",
            name: "Zoom",
            candidateBundleIDs: ["us.zoom.xos"],
            matchDomains: ["zoom.us", "zoomgov.com"],
            requiredPathPrefixes: ["/j/", "/s/", "/my/", "/w/"]
        )
    ]

    private static let byID: [String: BuiltInAppDefinition] = {
        var map: [String: BuiltInAppDefinition] = [:]
        map.reserveCapacity(all.count)
        for def in all {
            map[def.id] = def
        }
        return map
    }()

    private static let orderByID: [String: Int] = {
        var map: [String: Int] = [:]
        map.reserveCapacity(all.count)
        for (idx, def) in all.enumerated() {
            map[def.id] = idx
        }
        return map
    }()

    private static let byDomain: [String: [BuiltInAppDefinition]] = {
        var map: [String: [BuiltInAppDefinition]] = [:]
        for def in all {
            for domain in def.matchDomains {
                map[domain.lowercased(), default: []].append(def)
            }
        }
        return map
    }()

    public static func definition(for id: String) -> BuiltInAppDefinition? {
        byID[id]
    }

    /// Returns candidate built-in app definitions matching the URL's host suffixes, preserving registry order.
    public static func candidateDefinitions(for url: URL) -> [BuiltInAppDefinition] {
        guard let rawHost = url.host?.lowercased(), !rawHost.isEmpty else { return [] }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost

        var candidates: [BuiltInAppDefinition] = []
        var current = host[...]
        while true {
            if let defs = byDomain[String(current)] {
                candidates.append(contentsOf: defs)
            }
            guard let dot = current.firstIndex(of: ".") else { break }
            current = current[current.index(after: dot)...]
        }
        if candidates.count > 1 {
            candidates.sort { (orderByID[$0.id] ?? 0) < (orderByID[$1.id] ?? 0) }
        }
        return candidates
    }

    /// Rewrites certain web URLs to their native desktop URL scheme when opening directly in that app.
    public static func rewriteURLForNativeApp(_ url: URL, appID: String) -> URL {
        func stripDefaultPort(_ comps: inout URLComponents) {
            if comps.port == 443 || comps.port == 80 {
                comps.port = nil
            }
        }

        switch appID {
        case "figma":
            if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                stripDefaultPort(&comps)
                comps.scheme = "figma"
                return comps.url ?? url
            }
        case "linear":
            if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                stripDefaultPort(&comps)
                comps.scheme = "linear"
                return comps.url ?? url
            }
        case "notion":
            // Public `notion.site` pages should not be blindly rewritten to `notion://`
            if let host = url.host?.lowercased(), host == "notion.site" || host.hasSuffix(".notion.site") {
                return url
            }
            if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                stripDefaultPort(&comps)
                comps.scheme = "notion"
                return comps.url ?? url
            }
        case "microsoft-teams":
            // Skip blind scheme rewrite on root teams.microsoft.com/
            let trimmedPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if trimmedPath.isEmpty {
                return url
            }
            if var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                stripDefaultPort(&comps)
                comps.scheme = "msteams"
                return comps.url ?? url
            }
        case "zoom":
            // https://us02web.zoom.us/j/123456789?pwd=abc -> zoommtg://us02web.zoom.us/join?action=join&confno=123456789&pwd=abc
            let parts = url.pathComponents.filter { $0 != "/" }
            guard let host = url.host, !host.isEmpty else { return url }
            let supportedPrefixes: Set<String> = ["j", "s", "w", "my"]
            if let idx = parts.firstIndex(where: { supportedPrefixes.contains($0.lowercased()) }),
               idx + 1 < parts.count {
                let confno = parts[idx + 1]
                guard !confno.isEmpty else { return url }
                var zoomComps = URLComponents()
                zoomComps.scheme = "zoommtg"
                zoomComps.host = host
                zoomComps.path = "/join"
                var items: [URLQueryItem] = [
                    URLQueryItem(name: "action", value: "join"),
                    URLQueryItem(name: "confno", value: confno)
                ]
                if let origComps = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let pwd = origComps.queryItems?.first(where: { $0.name.lowercased() == "pwd" })?.value {
                    items.append(URLQueryItem(name: "pwd", value: pwd))
                }
                zoomComps.queryItems = items
                return zoomComps.url ?? url
            }
        case "spotify":
            // https://open.spotify.com/intl-en/track/XYZ -> spotify:track:XYZ
            var parts = url.pathComponents.filter { $0 != "/" }
            if let first = parts.first, first.lowercased().hasPrefix("intl-") {
                parts.removeFirst()
            }
            if parts.count >= 2, ["track", "album", "artist", "playlist", "episode", "show"].contains(parts[0].lowercased()) {
                if let spURL = URL(string: "spotify:\(parts[0].lowercased()):\(parts[1])") {
                    return spURL
                }
            }
        default:
            break
        }
        return url
    }
}
