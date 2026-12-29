import Foundation

// MARK: - Route Request & Decision

public struct RouteContext: Sendable {
    public let originalURL: URL
    public let sourceAppBundleID: String?
    public let isFnPressed: Bool
    public let isOptionPressed: Bool
    public let isAirDrop: Bool
    public let isFromBrowserExtension: Bool
    public let isScreenLocked: Bool
    public let selfBundleID: String

    public init(
        originalURL: URL,
        sourceAppBundleID: String? = nil,
        isFnPressed: Bool = false,
        isOptionPressed: Bool = false,
        isAirDrop: Bool = false,
        isFromBrowserExtension: Bool = false,
        isScreenLocked: Bool = false,
        selfBundleID: String = "dev.harshit.vane"
    ) {
        self.originalURL = originalURL
        self.sourceAppBundleID = sourceAppBundleID
        self.isFnPressed = isFnPressed
        self.isOptionPressed = isOptionPressed
        self.isAirDrop = isAirDrop
        self.isFromBrowserExtension = isFromBrowserExtension
        self.isScreenLocked = isScreenLocked
        self.selfBundleID = selfBundleID
    }
}

public struct RouteDecision: Sendable {
    public let originalURL: URL
    public let finalURL: URL
    public let destination: Destination
    public let matchedRuleName: String?
    public let openInBackground: Bool
    public let forceNewWindow: Bool
    public let trace: [String]
    public let elapsedMicroseconds: UInt64

    public init(
        originalURL: URL,
        finalURL: URL,
        destination: Destination,
        matchedRuleName: String?,
        openInBackground: Bool,
        forceNewWindow: Bool,
        trace: [String],
        elapsedMicroseconds: UInt64
    ) {
        self.originalURL = originalURL
        self.finalURL = finalURL
        self.destination = destination
        self.matchedRuleName = matchedRuleName
        self.openInBackground = openInBackground
        self.forceNewWindow = forceNewWindow
        self.trace = trace
        self.elapsedMicroseconds = elapsedMicroseconds
    }
}

// MARK: - Pre-compiled Regex Cache

public final class RegexCache: @unchecked Sendable {
    private final class Node {
        let key: String
        let value: Result<NSRegularExpression, Error>
        var prev: Node?
        var next: Node?

        init(key: String, value: Result<NSRegularExpression, Error>) {
            self.key = key
            self.value = value
        }
    }

    private let lock = NSLock()
    private let maxCapacity: Int
    private var map: [String: Node] = [:]
    private var head: Node? // Most recently used
    private var tail: Node? // Least recently used

    public init(maxCapacity: Int = 512) {
        self.maxCapacity = max(1, maxCapacity)
    }

    public func regex(for pattern: String) -> Result<NSRegularExpression, Error> {
        lock.lock()
        defer { lock.unlock() }

        if let existing = map[pattern] {
            moveToHead(existing)
            return existing.value
        }

        let compiled: Result<NSRegularExpression, Error>
        do {
            let re = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
            compiled = .success(re)
        } catch {
            compiled = .failure(error)
        }

        let node = Node(key: pattern, value: compiled)
        map[pattern] = node
        insertAtHead(node)

        if map.count > maxCapacity, let victim = tail {
            removeNode(victim)
            map.removeValue(forKey: victim.key)
        }

        return compiled
    }

    public func clear() {
        lock.lock()
        map.removeAll()
        head = nil
        tail = nil
        lock.unlock()
    }

    private func insertAtHead(_ node: Node) {
        node.prev = nil
        node.next = head
        head?.prev = node
        head = node
        if tail == nil {
            tail = node
        }
    }

    private func removeNode(_ node: Node) {
        node.prev?.next = node.next
        node.next?.prev = node.prev
        if head === node {
            head = node.next
        }
        if tail === node {
            tail = node.prev
        }
        node.prev = nil
        node.next = nil
    }

    private func moveToHead(_ node: Node) {
        guard head !== node else { return }
        removeNode(node)
        insertAtHead(node)
    }
}

// MARK: - Rule Engine

public final class RuleEngine: @unchecked Sendable {
    private let regexCache = RegexCache()
    public let transformer: URLTransformer

    public init(transformer: URLTransformer = URLTransformer()) {
        self.transformer = transformer
    }

    /// Strips leading scheme (`scheme://`) only when valid RFC 3986 scheme precedes `://`.
    private static func stripLeadingScheme(_ raw: String) -> String {
        guard let range = raw.range(of: "://") else { return raw }
        let schemePart = raw[..<range.lowerBound]
        guard let first = schemePart.first, first.isLetter, first.isASCII,
              schemePart.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "+" || $0 == "-" || $0 == ".") }) else {
            return raw
        }
        return String(raw[range.upperBound...])
    }

    /// Strips scheme (http/https) and leading www. for matching (matching documented UX semantics).
    public static func normalizedURLString(_ url: URL) -> String {
        let stripped = stripLeadingScheme(url.absoluteString)
        guard stripped != url.absoluteString else {
            // Non-hierarchical schemes (e.g. custom:foo?next=https://github.com/) keep full URL to prevent spoofing
            return url.absoluteString
        }
        var str = stripped
        if str.lowercased().hasPrefix("www.") {
            str = String(str.dropFirst(4))
        }
        return str
    }

    public static func normalizedHost(_ url: URL) -> String {
        guard let host = url.host?.lowercased() else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public func matches(matcher: URLMatcher, url: URL) -> Bool {
        let rawPattern = matcher.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPattern.isEmpty else { return false }

        switch matcher.kind {
        case .domain:
            let host = Self.normalizedHost(url)
            guard !host.isEmpty else { return false }
            let domains = rawPattern.split(separator: ",").map {
                cleanDomainToken(String($0), stripWWW: true)
            }.filter { !$0.isEmpty }
            return domains.contains { d in
                if d.hasPrefix("*.") {
                    let suffix = String(d.dropFirst(2))
                    guard !suffix.isEmpty else { return false }
                    return host.hasSuffix("." + suffix)
                }
                return host == d || host.hasSuffix("." + d)
            }

        case .hostname:
            // Preserve `www.` distinction for exact hostname matching
            guard let host = url.host?.lowercased(), !host.isEmpty else { return false }
            let hosts = rawPattern.split(separator: ",").map {
                cleanDomainToken(String($0), stripWWW: false)
            }.filter { !$0.isEmpty }
            return hosts.contains { host == $0 }

        case .urlPrefix:
            let norm = Self.normalizedURLString(url).lowercased()
            let pref = stripSchemeAndWWW(rawPattern).lowercased()
            return norm.hasPrefix(pref)

        case .urlContains:
            let norm = Self.normalizedURLString(url).lowercased()
            let full = url.absoluteString.lowercased()
            let needle = rawPattern.lowercased()
            return norm.contains(needle) || full.contains(needle)

        case .regex:
            switch regexCache.regex(for: rawPattern) {
            case .failure:
                return false
            case .success(let re):
                // Match against normalized URL first; if pattern references scheme (http/https), also test full URL.
                let norm = Self.normalizedURLString(url)
                let normRange = NSRange(norm.startIndex..., in: norm)
                if re.firstMatch(in: norm, options: [], range: normRange) != nil {
                    return true
                }
                let full = url.absoluteString
                let fullRange = NSRange(full.startIndex..., in: full)
                return re.firstMatch(in: full, options: [], range: fullRange) != nil
            }
        }
    }

    public func validateRegex(_ pattern: String) -> String? {
        switch regexCache.regex(for: pattern) {
        case .success: return nil
        case .failure(let error): return error.localizedDescription
        }
    }

    public func matches(rule: RoutingRule, url: URL, context: RouteContext) -> Bool {
        guard rule.enabled else { return false }
        if rule.airDropOnly && !context.isAirDrop {
            return false
        }

        let activeURLMatchers = rule.urlMatchers.filter {
            !$0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let hasURLMatchers = !activeURLMatchers.isEmpty
        let hasSourceApps = !rule.sourceApps.isEmpty
        guard hasURLMatchers || hasSourceApps || rule.airDropOnly else {
            return false
        }

        if hasURLMatchers {
            let matchedAnyURL = activeURLMatchers.contains { matches(matcher: $0, url: url) }
            if !matchedAnyURL { return false }
        }

        if hasSourceApps {
            guard let src = context.sourceAppBundleID?.lowercased() else { return false }
            let matchedAnySource = rule.sourceApps.contains { $0.lowercased() == src }
            if !matchedAnySource { return false }
        }

        return true
    }

    public func resolve(
        context: RouteContext,
        config: VaneConfig,
        installedBundleIDs: Set<String> = []
    ) -> RouteDecision {
        let start = DispatchTime.now().uptimeNanoseconds
        let normalizedInstalled = Set(installedBundleIDs.map { $0.lowercased() })
        var trace: [String] = []
        var workingURL = context.originalURL

        if let src = context.sourceAppBundleID {
            trace.append("Source app: \(src)")
        }

        // 1. Offline redirect unwrapping
        if config.advanced.expandRedirectsAndShortURLs {
            let unwrapped = URLCleaner.unwrapRedirects(workingURL)
            if unwrapped != workingURL {
                trace.append("Unwrapped redirect -> \(unwrapped.absoluteString)")
                workingURL = unwrapped
            }
        }

        // 2. Tracking parameter stripping
        if config.extras.removeTrackingOnOpen {
            let cleaned = URLCleaner.stripTrackingParameters(workingURL)
            if cleaned != workingURL {
                trace.append("Stripped tracking params -> \(cleaned.absoluteString)")
                workingURL = cleaned
            }
        }

        // 3. Global pre-rule JavaScript transform
        if config.advanced.globalTransformEnabled, !config.advanced.globalTransformScript.isEmpty {
            let outcome = transformer.transform(
                url: workingURL,
                script: config.advanced.globalTransformScript,
                sourceAppBundleID: context.sourceAppBundleID
            )
            if let err = outcome.errorMessage {
                trace.append("Global JS transform error (kept previous URL): \(err)")
            } else if outcome.changed {
                trace.append("Global JS transform changed URL -> \(outcome.url.absoluteString)")
                workingURL = outcome.url
            } else {
                trace.append("Global JS transform made no changes")
            }
        }

        // Helper to finalize with loop guard & timing
        func finalize(
            url: URL,
            destination: Destination,
            ruleName: String?,
            openInBackground: Bool = false,
            forceNewWindow: Bool = false
        ) -> RouteDecision {
            var safeDest = destination
            // Never recursively launch Vane itself
            if let targetID = safeDest.targetBundleID,
               targetID.lowercased() == context.selfBundleID.lowercased() {
                trace.append("Prevented self-routing loop; falling back to Prompt")
                safeDest = .prompt
            }
            let elapsedUs = (DispatchTime.now().uptimeNanoseconds - start) / 1_000
            return RouteDecision(
                originalURL: context.originalURL,
                finalURL: url,
                destination: safeDest,
                matchedRuleName: ruleName,
                openInBackground: openInBackground,
                forceNewWindow: forceNewWindow,
                trace: trace,
                elapsedMicroseconds: elapsedUs
            )
        }

        // Helper shared between beforeBuiltInApps and afterBuiltInApps
        func resolveMatchedRule(_ matched: RoutingRule, phase: String) -> RouteDecision {
            var postURL = workingURL
            if matched.transformEnabled && !matched.transformScript.isEmpty {
                let outcome = transformer.transform(
                    url: postURL,
                    script: matched.transformScript,
                    sourceAppBundleID: context.sourceAppBundleID
                )
                if let err = outcome.errorMessage {
                    trace.append("Rule '\(matched.name)' JS transform error: \(err)")
                } else if outcome.changed {
                    trace.append("Rule '\(matched.name)' JS transform -> \(outcome.url.absoluteString)")
                    postURL = outcome.url
                }
            }
            trace.append("Matched rule (\(phase)): '\(matched.name)' -> \(matched.destination.idKey)")
            var finalDest = matched.destination
            // Avoid sending a link straight back to the same non-browser sending app
            if case .app(let targetID) = finalDest,
               let src = context.sourceAppBundleID,
               targetID.lowercased() == src.lowercased() {
                let fallback = config.primaryDestination
                if case .app(let primaryID) = fallback, primaryID.lowercased() == src.lowercased() {
                    trace.append("Skipped loop back to sending app \(src); primary also matches sender, falling back to Prompt")
                    finalDest = .prompt
                } else {
                    trace.append("Skipped loop back to sending app \(src); falling back to Primary")
                    finalDest = fallback
                }
            }
            if finalDest == .prompt && context.isScreenLocked && config.prompt.skipWhenScreenLocked {
                trace.append("Screen locked -> skipping prompt to Alternative destination")
                finalDest = config.alternativeDestination
            }
            return finalize(
                url: postURL,
                destination: finalDest,
                ruleName: matched.name.isEmpty ? "Unnamed Rule" : matched.name,
                openInBackground: matched.openInBackground,
                forceNewWindow: matched.forceNewWindow
            )
        }

        // 4. Browser extension force-prompt override
        if context.isFromBrowserExtension && config.advanced.forcePromptFromExtension && !context.isOptionPressed {
            trace.append("Browser extension requested prompt")
            return finalize(url: workingURL, destination: .prompt, ruleName: "Browser Extension Prompt")
        }

        // 5. Fn key -> Alternative browser override
        if context.isFnPressed {
            trace.append("Fn key held -> Alternative destination (\(config.alternativeDestination.idKey))")
            return finalize(url: workingURL, destination: config.alternativeDestination, ruleName: "Alternative Browser (Fn)")
        }

        // 6. Rules configured to run BEFORE built-in Apps
        if let matched = matchRules(
            config.rules.filter { $0.runOrder == .beforeBuiltInApps },
            url: workingURL,
            context: context
        ) {
            return resolveMatchedRule(matched, phase: "before built-in")
        }

        // 7. Built-in Apps overrides
        if !config.builtInAppOverrides.isEmpty {
            for appDef in BuiltInAppsRegistry.candidateDefinitions(for: workingURL) {
                guard let overrideDest = config.builtInAppOverrides[appDef.id],
                      appDef.matches(url: workingURL) else {
                    continue
                }
                // Prevent loop back to the sending desktop app (e.g., Figma/Figma Beta)
                if let src = context.sourceAppBundleID?.lowercased(),
                   appDef.candidateBundleIDs.contains(where: { $0.lowercased() == src }) {
                    trace.append("Built-in app '\(appDef.name)' skipped (link originated from \(src))")
                    continue
                }
                if case .app(let targetID) = overrideDest {
                    if !normalizedInstalled.isEmpty && !normalizedInstalled.contains(targetID.lowercased()) {
                        trace.append("Built-in app '\(appDef.name)' target \(targetID) not installed; continuing")
                        continue
                    }
                    let isNativeCandidate = appDef.candidateBundleIDs.contains { $0.lowercased() == targetID.lowercased() }
                    let outURL: URL
                    if isNativeCandidate {
                        let rewritten = BuiltInAppsRegistry.rewriteURLForNativeApp(workingURL, appID: appDef.id)
                        if rewritten != workingURL {
                            trace.append("Built-in app '\(appDef.name)' scheme rewrite -> \(rewritten.absoluteString)")
                        }
                        outURL = rewritten
                    } else {
                        outURL = workingURL
                    }
                    trace.append("Matched built-in app '\(appDef.name)' -> \(targetID)")
                    return finalize(url: outURL, destination: overrideDest, ruleName: "App: \(appDef.name)")
                } else {
                    var finalDest = overrideDest
                    if finalDest == .prompt && context.isScreenLocked && config.prompt.skipWhenScreenLocked {
                        trace.append("Screen locked -> skipping built-in prompt to Alternative destination")
                        finalDest = config.alternativeDestination
                    }
                    trace.append("Matched built-in app '\(appDef.name)' -> \(finalDest.idKey)")
                    return finalize(url: workingURL, destination: finalDest, ruleName: "App: \(appDef.name)")
                }
            }
        }

        // 8. Rules configured to run AFTER built-in Apps
        if let matched = matchRules(
            config.rules.filter { $0.runOrder == .afterBuiltInApps },
            url: workingURL,
            context: context
        ) {
            return resolveMatchedRule(matched, phase: "after built-in")
        }

        // 9. Force HTTPS on unmatched http:// URLs (except local addresses)
        if config.extras.forceHTTPS {
            let upgraded = URLCleaner.upgradeToHTTPSIfAppropriate(workingURL)
            if upgraded != workingURL {
                trace.append("Upgraded HTTP -> HTTPS: \(upgraded.absoluteString)")
                workingURL = upgraded
            }
        }

        // 10. Primary destination fallback (respecting skipWhenScreenLocked)
        var fallbackDest = config.primaryDestination
        if fallbackDest == .prompt && context.isScreenLocked && config.prompt.skipWhenScreenLocked {
            trace.append("Screen locked -> skipping prompt to Alternative destination")
            fallbackDest = config.alternativeDestination
        } else {
            trace.append("No rule matched -> Primary destination (\(fallbackDest.idKey))")
        }

        return finalize(url: workingURL, destination: fallbackDest, ruleName: nil)
    }

    private func matchRules(_ rules: [RoutingRule], url: URL, context: RouteContext) -> RoutingRule? {
        for rule in rules {
            if matches(rule: rule, url: url, context: context) {
                return rule
            }
        }
        return nil
    }

    private func cleanDomainToken(_ raw: String, stripWWW: Bool) -> String {
        var s = Self.stripLeadingScheme(raw.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        if stripWWW && s.hasPrefix("www.") {
            s = String(s.dropFirst(4))
        }
        if let end = s.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) {
            s = String(s[..<end])
        }
        // Strip :port (skip bracketed IPv6 literals)
        if !s.hasPrefix("["), let colon = s.lastIndex(of: ":") {
            let portPart = s[s.index(after: colon)...]
            if !portPart.isEmpty && portPart.allSatisfy(\.isNumber) {
                s = String(s[..<colon])
            }
        }
        return s
    }

    private func stripSchemeAndWWW(_ raw: String) -> String {
        var s = Self.stripLeadingScheme(raw)
        if s.lowercased().hasPrefix("www.") {
            s = String(s.dropFirst(4))
        }
        return s
    }
}
