import Foundation

// MARK: - Route Request & Decision

public struct RouteContext: Sendable {
    public let originalURL: URL
    public let sourceAppBundleID: String?
    public let isFnPressed: Bool
    public let isScreenLocked: Bool
    public let selfBundleID: String

    public init(
        originalURL: URL,
        sourceAppBundleID: String? = nil,
        isFnPressed: Bool = false,
        isScreenLocked: Bool = false,
        selfBundleID: String = "dev.harshit.vane"
    ) {
        self.originalURL = originalURL
        self.sourceAppBundleID = sourceAppBundleID
        self.isFnPressed = isFnPressed
        self.isScreenLocked = isScreenLocked
        self.selfBundleID = selfBundleID
    }
}

public struct RouteDecision: Sendable {
    public var originalURL: URL
    public let finalURL: URL
    public var destination: Destination
    public var matchedRuleName: String?
    public let openInBackground: Bool
    public let forceNewWindow: Bool
    public var trace: [String]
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

// MARK: - Rule Engine

public enum RuleEngine {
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

    private static func compileRegex(_ pattern: String) throws -> NSRegularExpression {
        try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    public static func matches(matcher: URLMatcher, url: URL) -> Bool {
        let rawPattern = matcher.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawPattern.isEmpty else { return false }

        switch matcher.kind {
        case .domain:
            guard let host = url.hostWithoutWWW else { return false }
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
            let norm = normalizedURLString(url).lowercased()
            let pref = stripSchemeAndWWW(rawPattern).lowercased()
            return norm.hasPrefix(pref)

        case .urlContains:
            return url.absoluteString.lowercased().contains(rawPattern.lowercased())

        case .regex:
            guard let re = try? compileRegex(rawPattern) else { return false }
            func matches(_ candidate: String) -> Bool {
                re.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) != nil
            }
            // Match against normalized URL first; if pattern references scheme (http/https), also test full URL.
            return matches(normalizedURLString(url)) || matches(url.absoluteString)
        }
    }

    public static func validateRegex(_ pattern: String) -> String? {
        do {
            _ = try compileRegex(pattern)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    public static func matches(rule: RoutingRule, url: URL, context: RouteContext) -> Bool {
        guard rule.enabled else { return false }

        let activeURLMatchers = rule.urlMatchers.filter {
            !$0.pattern.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let hasURLMatchers = !activeURLMatchers.isEmpty
        let hasSourceApps = !rule.sourceApps.isEmpty
        guard hasURLMatchers || hasSourceApps else {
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

    public static func resolve(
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
        if config.advanced.unwrapRedirectsOffline {
            let unwrapped = URLCleaner.unwrapRedirects(workingURL)
            if unwrapped != workingURL {
                trace.append("Unwrapped redirect -> \(unwrapped.absoluteString)")
                workingURL = unwrapped
            }
        }

        // 2. Tracking parameter stripping
        if config.advanced.removeTrackingParameters {
            let cleaned = URLCleaner.stripTrackingParameters(workingURL)
            if cleaned != workingURL {
                trace.append("Stripped tracking params -> \(cleaned.absoluteString)")
                workingURL = cleaned
            }
        }

        func applyingScreenLock(to destination: Destination, skipping promptName: String = "prompt") -> Destination {
            guard destination == .prompt, context.isScreenLocked, config.prompt.skipWhenScreenLocked else {
                return destination
            }
            trace.append("Screen locked -> skipping \(promptName) to Alternative destination")
            return config.alternativeDestination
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
            return finalize(
                url: workingURL,
                destination: applyingScreenLock(to: finalDest),
                ruleName: matched.name.isEmpty ? "Unnamed Rule" : matched.name,
                openInBackground: matched.openInBackground,
                forceNewWindow: matched.forceNewWindow
            )
        }

        // 3. Fn key -> Alternative browser override
        if context.isFnPressed {
            trace.append("Fn key held -> Alternative destination (\(config.alternativeDestination.idKey))")
            return finalize(url: workingURL, destination: config.alternativeDestination, ruleName: "Alternative Browser (Fn)")
        }

        // 4. Rules configured to run BEFORE built-in Apps
        if let matched = matchRules(
            config.rules.filter { $0.runOrder == .beforeBuiltInApps },
            url: workingURL,
            context: context
        ) {
            return resolveMatchedRule(matched, phase: "before built-in")
        }

        // 5. Built-in Apps overrides
        if !config.builtInAppOverrides.isEmpty {
            for appDef in BuiltInAppsRegistry.candidateDefinitions(for: workingURL) {
                guard let overrideDest = config.builtInAppOverrides[appDef.id],
                      appDef.matches(url: workingURL) else {
                    continue
                }
                if case .app(let targetID) = overrideDest {
                    // Prevent loop back to the sending desktop app (e.g., Figma/Figma Beta)
                    // while still honoring overrides that route to a browser or different app.
                    if let src = context.sourceAppBundleID?.lowercased(),
                       targetID.lowercased() == src ||
                       (appDef.candidateBundleIDs.contains(where: { $0.lowercased() == src }) &&
                        appDef.candidateBundleIDs.contains(where: { $0.lowercased() == targetID.lowercased() })) {
                        trace.append("Built-in app '\(appDef.name)' skipped (link originated from \(src))")
                        continue
                    }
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
                    let finalDest = applyingScreenLock(to: overrideDest, skipping: "built-in prompt")
                    trace.append("Matched built-in app '\(appDef.name)' -> \(finalDest.idKey)")
                    return finalize(url: workingURL, destination: finalDest, ruleName: "App: \(appDef.name)")
                }
            }
        }

        // 6. Rules configured to run AFTER built-in Apps
        if let matched = matchRules(
            config.rules.filter { $0.runOrder == .afterBuiltInApps },
            url: workingURL,
            context: context
        ) {
            return resolveMatchedRule(matched, phase: "after built-in")
        }

        // 7. Primary destination fallback (respecting skipWhenScreenLocked)
        trace.append("No rule matched -> Primary destination (\(config.primaryDestination.idKey))")
        return finalize(url: workingURL, destination: applyingScreenLock(to: config.primaryDestination), ruleName: nil)
    }

    private static func matchRules(_ rules: [RoutingRule], url: URL, context: RouteContext) -> RoutingRule? {
        for rule in rules {
            if matches(rule: rule, url: url, context: context) {
                return rule
            }
        }
        return nil
    }

    private static func cleanDomainToken(_ raw: String, stripWWW: Bool) -> String {
        var s = stripLeadingScheme(raw.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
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

    private static func stripSchemeAndWWW(_ raw: String) -> String {
        var s = stripLeadingScheme(raw)
        if s.lowercased().hasPrefix("www.") {
            s = String(s.dropFirst(4))
        }
        return s
    }
}
