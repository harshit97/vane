import Foundation
import VaneCore

// Zero-Xcode Swift test runner (runs cleanly with Apple Command Line Tools alone).
final class MiniTestRunner {
    private var passed = 0
    private var failed = 0

    func run(_ name: String, _ block: () throws -> Void) {
        do {
            try block()
            passed += 1
            print("  ✓ \(name)")
        } catch {
            failed += 1
            fputs("  ✗ \(name): \(error)\n", stderr)
        }
    }

    func expect(_ condition: @autoclosure () -> Bool, _ msg: String = "Assertion failed", line: Int = #line) throws {
        if !condition() {
            throw TestFailure(message: "Line \(line): \(msg)")
        }
    }

    func expectEqual<T: Equatable>(_ a: T, _ b: T, _ msg: String = "", line: Int = #line) throws {
        if a != b {
            throw TestFailure(message: "Line \(line): expected \(b), got \(a) \(msg)")
        }
    }

    func finish() -> Never {
        print("\nVaneCoreTests: \(passed) passed, \(failed) failed")
        exit(failed == 0 ? 0 : 1)
    }

    struct TestFailure: Error, CustomStringConvertible {
        let message: String
        var description: String { message }
    }
}

let t = MiniTestRunner()

t.run("Domain matcher (exact, subdomain, comma-separated, *.sub)") {
    let matcher = URLMatcher(kind: .domain, pattern: "x.com, github.com")
    try t.expect(RuleEngine.matches(matcher: matcher, url: URL(string: "https://x.com/user")!))
    try t.expect(RuleEngine.matches(matcher: matcher, url: URL(string: "https://www.x.com/user")!))
    try t.expect(RuleEngine.matches(matcher: matcher, url: URL(string: "https://blog.x.com/post")!))
    try t.expect(RuleEngine.matches(matcher: matcher, url: URL(string: "https://gist.github.com/abc")!))
    try t.expect(!RuleEngine.matches(matcher: matcher, url: URL(string: "https://notx.com")!))
    try t.expect(!RuleEngine.matches(matcher: matcher, url: URL(string: "https://evilgithub.com")!))

    let subOnly = URLMatcher(kind: .domain, pattern: "*.example.com")
    try t.expect(RuleEngine.matches(matcher: subOnly, url: URL(string: "https://docs.example.com")!))
    try t.expect(!RuleEngine.matches(matcher: subOnly, url: URL(string: "https://example.com")!))
}

t.run("Hostname matcher") {
    let matcher = URLMatcher(kind: .hostname, pattern: "docs.apple.com, developer.apple.com")
    try t.expect(RuleEngine.matches(matcher: matcher, url: URL(string: "https://docs.apple.com/swift")!))
    try t.expect(RuleEngine.matches(matcher: matcher, url: URL(string: "https://developer.apple.com")!))
    try t.expect(!RuleEngine.matches(matcher: matcher, url: URL(string: "https://apple.com")!))
    try t.expect(!RuleEngine.matches(matcher: matcher, url: URL(string: "https://sub.docs.apple.com")!))
}

t.run("Prefix, Contains, and Regex matchers (+ bad regex safety)") {

    let prefix = URLMatcher(kind: .urlPrefix, pattern: "github.com/acme/")
    try t.expect(RuleEngine.matches(matcher: prefix, url: URL(string: "https://www.github.com/acme/repo")!))
    try t.expect(!RuleEngine.matches(matcher: prefix, url: URL(string: "https://github.com/other/repo")!))

    let contains = URLMatcher(kind: .urlContains, pattern: "/pull/")
    try t.expect(RuleEngine.matches(matcher: contains, url: URL(string: "https://github.com/org/repo/pull/42")!))
    try t.expect(!RuleEngine.matches(matcher: contains, url: URL(string: "https://github.com/org/repo/issues/42")!))

    let regex = URLMatcher(kind: .regex, pattern: #"^github\.com/[^/]+/[^/]+/pull/\d+$"#)
    try t.expect(RuleEngine.matches(matcher: regex, url: URL(string: "https://github.com/apple/swift/pull/1234")!))
    try t.expect(!RuleEngine.matches(matcher: regex, url: URL(string: "https://github.com/apple/swift/issues/1234")!))

    let badRegex = URLMatcher(kind: .regex, pattern: "[unterminated(")
    try t.expect(!RuleEngine.matches(matcher: badRegex, url: URL(string: "https://example.com")!))
    try t.expect(RuleEngine.validateRegex("[unterminated(") != nil)
    try t.expect(RuleEngine.validateRegex(#"^example\.com/foo$"#) == nil)
}

t.run("Rule AND/OR semantics and top-to-bottom ordering") {
    var config = VaneConfig()
    config.primaryDestination = .browser(bundleID: "com.apple.Safari")
    config.rules = [
        RoutingRule(
            name: "Slack GitHub -> Work Chrome",
            destination: .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1"),
            urlMatchers: [URLMatcher(kind: .domain, pattern: "github.com")],
            sourceApps: ["com.tinyspeck.slackmacgap"],
            openInBackground: true
        ),
        RoutingRule(
            name: "Any GitHub -> Personal Firefox",
            destination: .browser(bundleID: "org.mozilla.firefox"),
            urlMatchers: [URLMatcher(kind: .domain, pattern: "github.com")]
        )
    ]

    let fromSlack = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://github.com/org/repo")!,
            sourceAppBundleID: "com.tinyspeck.slackmacgap"
        ),
        config: config
    )
    try t.expectEqual(fromSlack.destination, .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1"))
    try t.expectEqual(fromSlack.matchedRuleName, "Slack GitHub -> Work Chrome")
    try t.expect(fromSlack.openInBackground)

    let fromMail = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://github.com/org/repo")!,
            sourceAppBundleID: "com.apple.mail"
        ),
        config: config
    )
    try t.expectEqual(fromMail.destination, .browser(bundleID: "org.mozilla.firefox"))
    try t.expectEqual(fromMail.matchedRuleName, "Any GitHub -> Personal Firefox")
}

t.run("Built-in Apps: Figma exclusions, Zoom rewrite, loop prevention, run order") {
    var config = VaneConfig()
    config.primaryDestination = .browser(bundleID: "com.apple.Safari")
    config.builtInAppOverrides["figma"] = .app(bundleID: "com.figma.Desktop")
    config.builtInAppOverrides["zoom"] = .app(bundleID: "us.zoom.xos")

    let figmaDoc = RuleEngine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/design/abc123/Mockup")!),
        config: config
    )
    try t.expectEqual(figmaDoc.destination, .app(bundleID: "com.figma.Desktop"))
    try t.expectEqual(figmaDoc.finalURL.scheme, "figma")

    let figmaLogin = RuleEngine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/login")!),
        config: config
    )
    try t.expectEqual(figmaLogin.destination, .browser(bundleID: "com.apple.Safari"))

    let figmaLoop = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://www.figma.com/design/abc123/Mockup")!,
            sourceAppBundleID: "com.figma.Desktop"
        ),
        config: config
    )
    try t.expectEqual(figmaLoop.destination, .browser(bundleID: "com.apple.Safari"))

    let zoom = RuleEngine.resolve(
        context: RouteContext(originalURL: URL(string: "https://us02web.zoom.us/j/987654321?pwd=xyz")!),
        config: config
    )
    try t.expectEqual(zoom.destination, .app(bundleID: "us.zoom.xos"))
    try t.expectEqual(zoom.finalURL.scheme, "zoommtg")
    try t.expect(zoom.finalURL.absoluteString.contains("confno=987654321"))

    config.rules = [
        RoutingRule(
            name: "After Built-In Figma",
            destination: .browser(bundleID: "com.google.Chrome"),
            urlMatchers: [URLMatcher(kind: .domain, pattern: "figma.com")],
            runOrder: .afterBuiltInApps
        )
    ]
    let afterOrder = RuleEngine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/file/xyz/Test")!),
        config: config
    )
    try t.expectEqual(afterOrder.destination, .app(bundleID: "com.figma.Desktop"))
}

t.run("Self-routing loop prevention, Fn override, Screen-lock override") {
    var config = VaneConfig()
    config.primaryDestination = .browser(bundleID: "dev.harshit.vane")
    let selfLoop = RuleEngine.resolve(context: RouteContext(originalURL: URL(string: "https://example.com")!), config: config)
    try t.expectEqual(selfLoop.destination, .prompt)

    config.primaryDestination = .prompt
    config.alternativeDestination = .browser(bundleID: "com.apple.Safari")
    config.prompt.skipWhenScreenLocked = true

    let fnDecision = RuleEngine.resolve(context: RouteContext(originalURL: URL(string: "https://example.com")!, isFnPressed: true), config: config)
    try t.expectEqual(fnDecision.destination, .browser(bundleID: "com.apple.Safari"))

    let lockDecision = RuleEngine.resolve(context: RouteContext(originalURL: URL(string: "https://example.com")!, isScreenLocked: true), config: config)
    try t.expectEqual(lockDecision.destination, .browser(bundleID: "com.apple.Safari"))
}

t.run("200+ Tracking parameter stripping (global & site-specific)") {
    try t.expect(URLCleaner.globalTrackingParams.count >= 200, "Expected >= 200 tracking params, got \(URLCleaner.globalTrackingParams.count)")

    let dirty = URL(string: "https://example.com/article?id=42&utm_source=newsletter&utm_campaign=fall&fbclid=abc123&gclid=xyz&keep=yes")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(dirty).absoluteString, "https://example.com/article?id=42&keep=yes")

    let ytDirty = URL(string: "https://www.youtube.com/watch?v=dQw4w9WgXcQ&si=abcdef&pp=123&t=30s")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(ytDirty).absoluteString, "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=30s")

    let xDirty = URL(string: "https://x.com/user/status/123?s=20&t=abc")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(xDirty).absoluteString, "https://x.com/user/status/123")
}

t.run("Offline redirect unwrapping (SafeLinks, Google, Slack, Proofpoint)") {
    let safeLinks = URL(string: "https://nam01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fgithub.com%2Fapple%2Fswift%3Futm_source%3Dmail&data=05")!
    let unwrapped = URLCleaner.unwrapRedirects(safeLinks)
    try t.expectEqual(unwrapped.host, "github.com")
    try t.expectEqual(URLCleaner.stripTrackingParameters(unwrapped).absoluteString, "https://github.com/apple/swift")

    let googleRedir = URL(string: "https://www.google.com/url?q=https://example.org/docs&sa=D")!
    try t.expectEqual(URLCleaner.unwrapRedirects(googleRedir).absoluteString, "https://example.org/docs")

    let slackRedir = URL(string: "https://slack-redir.net/link?url=https%3A%2F%2Flinear.app%2Fteam%2Fissue%2F12")!
    try t.expectEqual(URLCleaner.unwrapRedirects(slackRedir).absoluteString, "https://linear.app/team/issue/12")

    let proofpoint = URL(string: "https://urldefense.com/v3/__https://docs.swift.org/swift-book/__;!!abc123")!
    try t.expectEqual(URLCleaner.unwrapRedirects(proofpoint).absoluteString, "https://docs.swift.org/swift-book/")
}

t.run("Chromium & Firefox profile parsing + launch arguments") {
    let localState = """
    {
      "profile": {
        "info_cache": {
          "Default": { "name": "Personal" },
          "Profile 1": { "name": "Work" },
          "Guest Profile": { "name": "Guest" }
        }
      }
    }
    """.data(using: .utf8)!
    let chromeProfiles = BrowserDiscovery.parseChromiumLocalState(data: localState, browserBundleID: "com.google.Chrome")
    try t.expectEqual(chromeProfiles.count, 2)
    try t.expectEqual(chromeProfiles[0].directory, "Default")
    try t.expectEqual(chromeProfiles[1].displayName, "Work")

    let ffIni = """
    [Profile0]
    Name=Work
    Path=Profiles/abc.Work
    [Profile1]
    Name=Personal
    Path=Profiles/xyz.Personal
    """
    let ffProfiles = BrowserDiscovery.parseFirefoxProfilesIni(contents: ffIni, browserBundleID: "org.mozilla.firefox")
    try t.expectEqual(ffProfiles.map(\.displayName), ["Personal", "Work"])

    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1", isPrivate: false),
            url: URL(string: "https://example.com")!
        ),
        ["--profile-directory=Profile 1", "--", "https://example.com"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.microsoft.edgemac", profileDirectory: nil, isPrivate: true),
            url: URL(string: "https://example.com")!
        ),
        ["--inprivate", "--", "https://example.com"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "org.mozilla.firefox", profileDirectory: nil, isPrivate: true),
            url: URL(string: "https://example.com")!
        ),
        ["-private-window", "https://example.com"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1", isPrivate: true),
            url: URL(fileURLWithPath: "/tmp/my report.html")
        ),
        ["--profile-directory=Profile 1", "--incognito", "--", "file:///tmp/my%20report.html"]
    )
}

t.run("ConfigStore round-trip & hot-path routing speed (< 2000 µs)") {
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let cfgURL = tmpDir.appendingPathComponent("config.json")
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    let store = ConfigStore(configURL: cfgURL)
    store.update { cfg in
        cfg.primaryDestination = .browser(bundleID: "com.apple.Safari")
        cfg.rules.append(RoutingRule(
            name: "Fast Regex",
            destination: .browser(bundleID: "com.google.Chrome"),
            urlMatchers: [URLMatcher(kind: .regex, pattern: #"^github\.com/harshit/.*$"#)]
        ))
    }

    let reloaded = ConfigStore(configURL: cfgURL)
    try t.expectEqual(reloaded.config.primaryDestination, .browser(bundleID: "com.apple.Safari"))
    try t.expectEqual(reloaded.config.rules.count, 1)

    let url = URL(string: "https://github.com/harshit/vane")!
    _ = RuleEngine.resolve(context: RouteContext(originalURL: url), config: reloaded.config)
    let decision = RuleEngine.resolve(context: RouteContext(originalURL: url), config: reloaded.config)
    try t.expectEqual(decision.matchedRuleName, "Fast Regex")
    try t.expect(decision.elapsedMicroseconds < 2_000, "Latency \(decision.elapsedMicroseconds) µs exceeded 2000 µs")
    print("    (hot-path regex routing latency: \(decision.elapsedMicroseconds) µs)")
}

// MARK: - Batch A Regression Tests

t.run("Tolerant VaneConfig decoding & Destination normalization/idKey collision fix") {
    let minimalJSON = """
    {
      "primaryDestination": { "browser": { "bundleID": "com.apple.Safari", "profileDirectory": "" } },
      "rules": [
        { "name": "Partial Rule", "destination": { "prompt": {} } }
      ],
      "shownBrowsers": [
        { "id": "stale-id-should-be-ignored", "destination": { "browser": { "bundleID": "com.google.Chrome", "profileDirectory": "Work" } } }
      ],
      "prompt": {},
      "advanced": { "hotkeys": {} }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(VaneConfig.self, from: minimalJSON)
    try t.expectEqual(decoded.primaryDestination, .browser(bundleID: "com.apple.Safari", profileDirectory: nil, isPrivate: false))
    try t.expectEqual(decoded.primaryDestination.profileDirectory, nil)
    try t.expectEqual(decoded.rules.count, 1)
    try t.expectEqual(decoded.rules[0].name, "Partial Rule")
    try t.expectEqual(decoded.rules[0].enabled, true)
    try t.expectEqual(decoded.rules[0].runOrder, .beforeBuiltInApps)
    try t.expectEqual(decoded.shownBrowsers.count, 1)
    try t.expectEqual(decoded.shownBrowsers[0].id, "browser:com.google.Chrome:Work")
    try t.expectEqual(decoded.shownBrowsers[0].visible, true)

    // nil vs "" normalization in Equatable & Hashable
    let dNil = Destination.browser(bundleID: "com.google.Chrome", profileDirectory: nil, isPrivate: false)
    let dEmpty = Destination.browser(bundleID: "com.google.Chrome", profileDirectory: "", isPrivate: false)
    try t.expectEqual(dNil, dEmpty)
    try t.expectEqual(dNil.hashValue, dEmpty.hashValue)
    try t.expectEqual(dNil.idKey, dEmpty.idKey)

    // profileDirectory containing `:private` must NOT collide with `isPrivate: true`
    let dColon = Destination.browser(bundleID: "com.google.Chrome", profileDirectory: "foo:private", isPrivate: false)
    let dPriv = Destination.browser(bundleID: "com.google.Chrome", profileDirectory: "foo", isPrivate: true)
    try t.expect(dColon.idKey != dPriv.idKey, "idKey collision: \(dColon.idKey) == \(dPriv.idKey)")
    try t.expect(dColon != dPriv)
}

t.run("ConfigStore corrupt backup deduplication") {
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("vane-batch-a-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

    // Corrupt config should expose lastLoadError and not spawn duplicate backups
    let cfgURL = tmpDir.appendingPathComponent("config.json")
    try Data("{ not valid json".utf8).write(to: cfgURL)
    let s1 = ConfigStore(configURL: cfgURL)
    let s2 = ConfigStore(configURL: cfgURL)
    try t.expect(s1.lastLoadError != nil)
    try t.expect(s2.lastLoadError != nil)
    let backups = try FileManager.default.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: nil)
        .filter { $0.lastPathComponent.hasPrefix("config.corrupt-") }
    try t.expectEqual(backups.count, 1, "Expected exactly 1 corrupt backup, got \(backups.count)")
}

t.run("URLCleaner regression: non-destructive params, anchored hosts, encoding preservation, IPv4/IPv6") {
    // Generic / app-breaking params must NOT be stripped globally
    let safeParamsURL = URL(string: "https://example.com/search?j=1&l=en&u=alice&nd=2&pt=3&th=1&qid=9&psc=1&smid=x&partner=foo&promo=save&at_token=secret&mc_id=42&pk_key=abc&ved=keep&trk=keep")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(safeParamsURL).absoluteString, safeParamsURL.absoluteString)

    // Site-specific params moved to Google / Amazon / LinkedIn
    let googleURL = URL(string: "https://www.google.com/search?q=swift&ved=123&ei=456&oq=sw")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(googleURL).absoluteString, "https://www.google.com/search?q=swift")
    let amazonURL = URL(string: "https://www.amazon.com/dp/B012345678?qid=999&psc=1&th=1&smid=ATVPDKIKX0DER")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(amazonURL).absoluteString, "https://www.amazon.com/dp/B012345678")
    let liURL = URL(string: "https://www.linkedin.com/in/example/?trk=public&trkinfo=abc")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(liURL).absoluteString, "https://www.linkedin.com/in/example/")

    // Raw encoding & valueless flag preservation
    let encodedURL = URL(string: "https://example.com/items?debug&q=a%2Fb+c&utm_source=x")!
    try t.expectEqual(URLCleaner.stripTrackingParameters(encodedURL).absoluteString, "https://example.com/items?debug&q=a%2Fb+c")

    // Anchored redirect hosts (no spoofing via substring/suffix)
    let evilFB = URL(string: "https://evilfacebook.com/l.php?u=https%3A%2F%2Fattacker.example")!
    try t.expectEqual(URLCleaner.unwrapRedirects(evilFB).absoluteString, evilFB.absoluteString)
    let evilIG = URL(string: "https://notinstagram.com/l.php?u=https%3A%2F%2Fattacker.example")!
    try t.expectEqual(URLCleaner.unwrapRedirects(evilIG).absoluteString, evilIG.absoluteString)
    let evilMsg = URL(string: "https://fakemessenger.com/l.php?u=https%3A%2F%2Fattacker.example")!
    try t.expectEqual(URLCleaner.unwrapRedirects(evilMsg).absoluteString, evilMsg.absoluteString)
    let evilGoogle = URL(string: "https://evil.google.attacker.com/url?q=https://attacker.example")!
    try t.expectEqual(URLCleaner.unwrapRedirects(evilGoogle).absoluteString, evilGoogle.absoluteString)

    // Proofpoint v3 last `__;` & `*` escape + no double-decode
    let ppNested = URL(string: "https://urldefense.com/v3/__https://example.com/a__b__;!!xyz__;!!end")!
    try t.expectEqual(URLCleaner.unwrapRedirects(ppNested).absoluteString, "https://example.com/a__b__;!!xyz")
    let ppStar = URL(string: "https://urldefense.com/v3/__https://example.com/foo**bar__;!!abc")!
    try t.expectEqual(URLCleaner.unwrapRedirects(ppStar).absoluteString, "https://example.com/foo*bar")
    let safeLinksEncoded = URL(string: "https://nam01.safelinks.protection.outlook.com/?url=https%3A%2F%2Fexample.com%2F%3Fp%3Da%252Fb")!
    try t.expectEqual(URLCleaner.unwrapRedirects(safeLinksEncoded).absoluteString, "https://example.com/?p=a%2Fb")

    // isLocalOrPrivateHost proper IP parsing
    try t.expect(!URLCleaner.isLocalOrPrivateHost("10.example.com"))
    try t.expect(!URLCleaner.isLocalOrPrivateHost("127.example.com"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("localhost"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("printer.local"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("192.168.1.10"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("127.0.0.1"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("100.64.0.1"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("[::ffff:127.0.0.1]"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("[::1]"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("[fe80::1%en0]"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("fd12:3456:789a::1"))
    try t.expect(!URLCleaner.isLocalOrPrivateHost("93.184.216.34"))
}

t.run("RuleEngine & BuiltInApps regression: afterBuiltInApps guards, case-insensitive IDs, scheme safety, hostname www, Zoom/Spotify/Notion/Teams") {

    // afterBuiltInApps must enforce sending-app loop prevention (including when primaryDestination also matches sender!)
    var cfg = VaneConfig()
    cfg.primaryDestination = .app(bundleID: "com.acme.Reader")
    cfg.alternativeDestination = .browser(bundleID: "com.apple.Safari")
    cfg.prompt.skipWhenScreenLocked = true
    cfg.rules = [
        RoutingRule(
            name: "After Loop",
            destination: .app(bundleID: "com.acme.Reader"),
            urlMatchers: [URLMatcher(kind: .domain, pattern: "example.com")],
            runOrder: .afterBuiltInApps
        )
    ]
    let afterLoop = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://example.com/doc")!,
            sourceAppBundleID: "com.acme.Reader",
            isScreenLocked: true
        ),
        config: cfg
    )
    // Primary also matches sender -> falls back to .prompt -> screen locked skips to alternative
    try t.expectEqual(afterLoop.destination, .browser(bundleID: "com.apple.Safari"))

    // Built-in app override to .prompt respects skipWhenScreenLocked
    var builtInPromptCfg = VaneConfig()
    builtInPromptCfg.primaryDestination = .browser(bundleID: "com.google.Chrome")
    builtInPromptCfg.alternativeDestination = .browser(bundleID: "org.mozilla.firefox")
    builtInPromptCfg.prompt.skipWhenScreenLocked = true
    builtInPromptCfg.builtInAppOverrides["figma"] = .prompt
    let figmaLocked = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://www.figma.com/design/123/Test")!,
            isScreenLocked: true
        ),
        config: builtInPromptCfg
    )
    try t.expectEqual(figmaLocked.destination, .browser(bundleID: "org.mozilla.firefox"))

    // Case-insensitive installedBundleIDs matching
    var caseCfg = VaneConfig()
    caseCfg.primaryDestination = .browser(bundleID: "com.apple.Safari")
    caseCfg.builtInAppOverrides["figma"] = .app(bundleID: "com.figma.desktop")
    let caseMatch = RuleEngine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/design/123/Test")!),
        config: caseCfg,
        installedBundleIDs: ["COM.FIGMA.DESKTOP"]
    )
    try t.expectEqual(caseMatch.destination, .app(bundleID: "com.figma.desktop"))
    try t.expectEqual(caseMatch.finalURL.scheme, "figma")

    // Custom non-native app overriding a built-in must NOT get native scheme rewritten
    var customOverrideCfg = VaneConfig()
    customOverrideCfg.primaryDestination = .browser(bundleID: "com.apple.Safari")
    customOverrideCfg.builtInAppOverrides["figma"] = .app(bundleID: "com.example.MyFigmaWrapper")
    let customOverride = RuleEngine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/design/123/Test")!),
        config: customOverrideCfg,
        installedBundleIDs: ["com.example.MyFigmaWrapper"]
    )
    try t.expectEqual(customOverride.destination, .app(bundleID: "com.example.MyFigmaWrapper"))
    try t.expectEqual(customOverride.finalURL.scheme, "https")

    // Non-hierarchical scheme spoofing blocked
    let spoof = URL(string: "custom:foo?next=https://github.com/org/repo")!
    try t.expect(!RuleEngine.matches(matcher: URLMatcher(kind: .urlPrefix, pattern: "github.com/"), url: spoof))

    // Exact hostname must distinguish `www.`
    let wwwMatcher = URLMatcher(kind: .hostname, pattern: "example.com")
    try t.expect(RuleEngine.matches(matcher: wwwMatcher, url: URL(string: "https://example.com/a")!))
    try t.expect(!RuleEngine.matches(matcher: wwwMatcher, url: URL(string: "https://www.example.com/a")!))

    // cleanDomainToken strips :port/?query/#frag and rejects degenerate `*.`
    let portMatcher = URLMatcher(kind: .domain, pattern: "example.com:8443/path?x=1#top")
    try t.expect(RuleEngine.matches(matcher: portMatcher, url: URL(string: "https://sub.example.com/other")!))
    try t.expect(!RuleEngine.matches(matcher: URLMatcher(kind: .domain, pattern: "*."), url: URL(string: "https://example.com")!))

    // Empty-pattern matcher must not break sourceApps-only rule
    let srcRule = RoutingRule(
        name: "Slack Empty Matcher",
        destination: .browser(bundleID: "com.google.Chrome"),
        urlMatchers: [URLMatcher(kind: .domain, pattern: "   ")],
        sourceApps: ["com.tinyspeck.slackmacgap"]
    )
    try t.expect(RuleEngine.matches(
        rule: srcRule,
        url: URL(string: "https://example.com")!,
        context: RouteContext(originalURL: URL(string: "https://example.com")!, sourceAppBundleID: "com.tinyspeck.slackmacgap")
    ))

    // Zoom pwd percent-encoding & /s/, /w/, /my/ handling
    let zoomEncoded = BuiltInAppsRegistry.rewriteURLForNativeApp(
        URL(string: "https://us02web.zoom.us/J/123456?pwd=a%26b%3Dc")!,
        appID: "zoom"
    )
    try t.expectEqual(zoomEncoded.scheme, "zoommtg")
    let zoomItems = URLComponents(url: zoomEncoded, resolvingAgainstBaseURL: false)?.queryItems ?? []
    try t.expectEqual(zoomItems.first(where: { $0.name == "pwd" })?.value, "a&b=c")
    try t.expectEqual(zoomItems.first(where: { $0.name == "confno" })?.value, "123456")

    // Spotify /intl-xx/ prefix handling
    let spotifyIntl = BuiltInAppsRegistry.rewriteURLForNativeApp(
        URL(string: "https://open.spotify.com/intl-en/track/4cOdK2wGLETKBW3PvgPWqT")!,
        appID: "spotify"
    )
    try t.expectEqual(spotifyIntl.absoluteString, "spotify:track:4cOdK2wGLETKBW3PvgPWqT")

    // Notion.site & root teams.microsoft.com/ skip blind rewrite; :443 stripped
    let notionSite = URL(string: "https://team.notion.site/Public-Page")!
    try t.expectEqual(BuiltInAppsRegistry.rewriteURLForNativeApp(notionSite, appID: "notion").scheme, "https")
    let teamsRoot = URL(string: "https://teams.microsoft.com/")!
    try t.expectEqual(BuiltInAppsRegistry.rewriteURLForNativeApp(teamsRoot, appID: "microsoft-teams").scheme, "https")
    let figmaPort = URL(string: "https://www.figma.com:443/design/abc/Test")!
    try t.expectEqual(BuiltInAppsRegistry.rewriteURLForNativeApp(figmaPort, appID: "figma").absoluteString, "figma://www.figma.com/design/abc/Test")
}

t.run("BrowserDiscovery regression: CLI injection rejection, [ProfileGroups], dedupe, initials, supportsProfiles, LibreWolf") {
    // Reject leading-dash profileDirectory & URLs that are neither web nor file
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: "--user-data-dir=/tmp/evil", isPrivate: false),
            url: URL(string: "https://example.com")!
        ),
        []
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: nil, isPrivate: true),
            url: URL(string: "javascript:alert(1)")!
        ),
        []
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.operasoftware.Opera", profileDirectory: nil, isPrivate: true),
            url: URL(string: "https://example.com")!
        ),
        ["--private", "--", "https://example.com"]
    )

    // LibreWolf profile dir configured
    try t.expectEqual(BrowserDiscovery.spec(for: "org.mozilla.librewolf")?.dataDirectoryRelativePath, "LibreWolf")

    // Ignore [ProfileGroups] and deduplicate profile names
    let ffIni = """
    [ProfileGroups]
    Name=ShouldBeIgnored
    [Profile0]
    Name=Work
    Path=Profiles/a.Work
    [Profile1]
    Name=work
    Path=Profiles/b.Work
    [Profile2]
    Name=Personal
    Path=Profiles/c.Personal
    """
    let parsed = BrowserDiscovery.parseFirefoxProfilesIni(contents: ffIni, browserBundleID: "org.mozilla.firefox")
    try t.expectEqual(parsed.map(\.displayName), ["Personal", "Work"])

    // Initials edge cases
    try t.expectEqual(BrowserProfileInfo(browserBundleID: "x", directory: "1", displayName: "  (Work)  Profile! ").initials, "WP")
    try t.expectEqual(BrowserProfileInfo(browserBundleID: "x", directory: "2", displayName: "---").initials, "?")

    // buildCatalog respects supportsProfiles
    let noProfileBrowser = DiscoveredBrowser(
        bundleID: "com.example.NoProf",
        name: "NoProf",
        appURL: URL(fileURLWithPath: "/Applications/NoProf.app"),
        family: .other,
        supportsProfiles: false,
        supportsPrivateMode: false,
        privateFlag: nil,
        profiles: [
            BrowserProfileInfo(browserBundleID: "com.example.NoProf", directory: "A", displayName: "A"),
            BrowserProfileInfo(browserBundleID: "com.example.NoProf", directory: "B", displayName: "B")
        ]
    )
    let catalog = BrowserDiscovery.buildCatalog(from: [noProfileBrowser])
    try t.expectEqual(catalog.count, 1)
}

// MARK: - Batch B Regression Tests

t.run("BrowserDiscovery.launchArguments with url: nil and Safari/WebKit forceNewWindow") {
    // App-only launches (url: nil)
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 2", isPrivate: false),
            url: nil
        ),
        ["--profile-directory=Profile 2"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "org.mozilla.firefox", profileDirectory: nil, isPrivate: true),
            url: nil
        ),
        ["-private-window"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.apple.Safari", profileDirectory: nil, isPrivate: false),
            url: nil,
            forceNewWindow: true
        ),
        []
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.kagi.kagimacOS", profileDirectory: nil, isPrivate: false),
            url: nil,
            forceNewWindow: true
        ),
        []
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "company.thebrowser.Browser", profileDirectory: nil, isPrivate: false),
            url: nil,
            forceNewWindow: true
        ),
        []
    )

    // Chromium/Opera/Gecko forceNewWindow flags
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: nil, isPrivate: false),
            url: nil,
            forceNewWindow: true
        ),
        ["--new-window"]
    )
    // Gecko -new-window and -private-window MUST pass URL directly (no `--`) so handleFlagWithParam binds it
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "org.mozilla.firefox", profileDirectory: nil, isPrivate: false),
            url: URL(string: "https://example.com")!,
            forceNewWindow: true
        ),
        ["-new-window", "https://example.com"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "org.mozilla.firefox", profileDirectory: "Work", isPrivate: true),
            url: URL(string: "https://example.com")!
        ),
        ["-P", "Work", "-private-window", "https://example.com"]
    )
    // Chromium still uses `--` before URL
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1", isPrivate: true),
            url: URL(string: "https://example.com")!
        ),
        ["--profile-directory=Profile 1", "--incognito", "--", "https://example.com"]
    )
}

t.run("URLCleaner preserves functional params (Calendar eid, Maps cid, NYT gift, Medium friend, Reddit context, Substack)") {
    let cases: [(String, String)] = [
        (
            "https://calendar.google.com/calendar/event?eid=YWJjMTIz&utm_source=email",
            "https://calendar.google.com/calendar/event?eid=YWJjMTIz"
        ),
        (
            "https://maps.google.com/?cid=123456789&fbclid=xyz",
            "https://maps.google.com/?cid=123456789"
        ),
        (
            "https://www.nytimes.com/2026/01/01/tech/story.html?unlocked_article_code=1.abc.def&smid=url-share",
            "https://www.nytimes.com/2026/01/01/tech/story.html?unlocked_article_code=1.abc.def"
        ),
        (
            "https://medium.com/@author/post-123?sk=friendtoken&source=friends_link",
            "https://medium.com/@author/post-123?sk=friendtoken"
        ),
        (
            "https://www.reddit.com/r/swift/comments/abc/title/def/?context=3&share_id=xyz",
            "https://www.reddit.com/r/swift/comments/abc/title/def/?context=3"
        ),
        (
            "https://open.substack.com/pub/example/p/hello?publication_id=42&post_id=99&r=track",
            "https://open.substack.com/pub/example/p/hello?publication_id=42&post_id=99"
        )
    ]
    for (input, expected) in cases {
        let cleaned = URLCleaner.stripTrackingParameters(URL(string: input)!)
        try t.expectEqual(cleaned.absoluteString, expected, "Failed for \(input)")
    }
}

t.run("Built-in app browser override applies even when clicked from native desktop app") {
    var cfg = VaneConfig()
    cfg.builtInAppOverrides["figma"] = .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1", isPrivate: false)

    let fromFigmaToBrowser = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://www.figma.com/design/abc/Spec")!,
            sourceAppBundleID: "com.figma.Desktop"
        ),
        config: cfg
    )
    try t.expectEqual(
        fromFigmaToBrowser.destination,
        .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1", isPrivate: false)
    )

    // Native app override still skips to prevent loop back to Figma
    cfg.builtInAppOverrides["figma"] = .app(bundleID: "com.figma.Desktop")
    cfg.primaryDestination = .browser(bundleID: "com.apple.Safari", profileDirectory: nil, isPrivate: false)
    let fromFigmaToNative = RuleEngine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://www.figma.com/design/abc/Spec")!,
            sourceAppBundleID: "com.figma.Desktop"
        ),
        config: cfg,
        installedBundleIDs: ["com.figma.Desktop"]
    )
    try t.expectEqual(fromFigmaToNative.destination, cfg.primaryDestination)
}

t.run("ConfigStore live reload catches in-place truncate+write edits") {
    let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("vane-cfg-inplace-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }
    let cfgURL = tmpDir.appendingPathComponent("config.json")

    let store = ConfigStore(configURL: cfgURL)
    store.save(VaneConfig())
    let sem = DispatchSemaphore(value: 0)
    var reloadedFlag = false
    store.onReload = { cfg in
        if cfg.advanced.expandShortURLsOnline {
            reloadedFlag = true
            sem.signal()
        }
    }
    store.startWatching()
    defer { store.stopWatching() }

    // Perform an IN-PLACE truncate+write (same inode, not atomic rename)
    var updated = VaneConfig()
    updated.advanced.expandShortURLsOnline = true
    let data = try JSONEncoder().encode(updated)
    let fh = try FileHandle(forWritingTo: cfgURL)
    try fh.truncate(atOffset: 0)
    try fh.write(contentsOf: data)
    try fh.close()

    let res = sem.wait(timeout: .now() + 2.0)
    try t.expect(res == .success && reloadedFlag, "Expected kqueue file watcher to catch in-place edit")
}

t.run("BuiltInAppsRegistry indexed lookup") {
    let figmaCandidates = BuiltInAppsRegistry.candidateDefinitions(for: URL(string: "https://www.figma.com/design/abc/Test")!)
    try t.expect(figmaCandidates.contains(where: { $0.id == "figma" }))
    let emptyCandidates = BuiltInAppsRegistry.candidateDefinitions(for: URL(string: "https://totally-unknown.example.org/foo")!)
    try t.expectEqual(emptyCandidates.count, 0)
}

t.run("Mixed-case site tracking params are stripped") {
    let cases = [
        ("https://x.substack.com/p/a?isFreemail=true&keep=1", "https://x.substack.com/p/a?keep=1"),
        ("https://www.aliexpress.com/item/1.html?curpageLogUid=abc&keep=1", "https://www.aliexpress.com/item/1.html?keep=1")
    ]
    for (input, expected) in cases {
        try t.expectEqual(URLCleaner.stripTrackingParameters(URL(string: input)!).absoluteString, expected)
    }
}

t.finish()
