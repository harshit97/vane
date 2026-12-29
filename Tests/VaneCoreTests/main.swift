import CoreGraphics
import Foundation
import VaneCore
import Vision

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
    let engine = RuleEngine()
    let matcher = URLMatcher(kind: .domain, pattern: "x.com, github.com")
    try t.expect(engine.matches(matcher: matcher, url: URL(string: "https://x.com/user")!))
    try t.expect(engine.matches(matcher: matcher, url: URL(string: "https://www.x.com/user")!))
    try t.expect(engine.matches(matcher: matcher, url: URL(string: "https://blog.x.com/post")!))
    try t.expect(engine.matches(matcher: matcher, url: URL(string: "https://gist.github.com/abc")!))
    try t.expect(!engine.matches(matcher: matcher, url: URL(string: "https://notx.com")!))
    try t.expect(!engine.matches(matcher: matcher, url: URL(string: "https://evilgithub.com")!))

    let subOnly = URLMatcher(kind: .domain, pattern: "*.example.com")
    try t.expect(engine.matches(matcher: subOnly, url: URL(string: "https://docs.example.com")!))
    try t.expect(!engine.matches(matcher: subOnly, url: URL(string: "https://example.com")!))
}

t.run("Hostname matcher") {
    let engine = RuleEngine()
    let matcher = URLMatcher(kind: .hostname, pattern: "docs.apple.com, developer.apple.com")
    try t.expect(engine.matches(matcher: matcher, url: URL(string: "https://docs.apple.com/swift")!))
    try t.expect(engine.matches(matcher: matcher, url: URL(string: "https://developer.apple.com")!))
    try t.expect(!engine.matches(matcher: matcher, url: URL(string: "https://apple.com")!))
    try t.expect(!engine.matches(matcher: matcher, url: URL(string: "https://sub.docs.apple.com")!))
}

t.run("Prefix, Contains, and Regex matchers (+ bad regex safety)") {
    let engine = RuleEngine()

    let prefix = URLMatcher(kind: .urlPrefix, pattern: "github.com/acme/")
    try t.expect(engine.matches(matcher: prefix, url: URL(string: "https://www.github.com/acme/repo")!))
    try t.expect(!engine.matches(matcher: prefix, url: URL(string: "https://github.com/other/repo")!))

    let contains = URLMatcher(kind: .urlContains, pattern: "/pull/")
    try t.expect(engine.matches(matcher: contains, url: URL(string: "https://github.com/org/repo/pull/42")!))
    try t.expect(!engine.matches(matcher: contains, url: URL(string: "https://github.com/org/repo/issues/42")!))

    let regex = URLMatcher(kind: .regex, pattern: #"^github\.com/[^/]+/[^/]+/pull/\d+$"#)
    try t.expect(engine.matches(matcher: regex, url: URL(string: "https://github.com/apple/swift/pull/1234")!))
    try t.expect(!engine.matches(matcher: regex, url: URL(string: "https://github.com/apple/swift/issues/1234")!))

    let badRegex = URLMatcher(kind: .regex, pattern: "[unterminated(")
    try t.expect(!engine.matches(matcher: badRegex, url: URL(string: "https://example.com")!))
    try t.expect(engine.validateRegex("[unterminated(") != nil)
    try t.expect(engine.validateRegex(#"^example\.com/foo$"#) == nil)
}

t.run("Rule AND/OR semantics and top-to-bottom ordering") {
    let engine = RuleEngine()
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

    let fromSlack = engine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://github.com/org/repo")!,
            sourceAppBundleID: "com.tinyspeck.slackmacgap"
        ),
        config: config
    )
    try t.expectEqual(fromSlack.destination, .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1"))
    try t.expectEqual(fromSlack.matchedRuleName, "Slack GitHub -> Work Chrome")
    try t.expect(fromSlack.openInBackground)

    let fromMail = engine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://github.com/org/repo")!,
            sourceAppBundleID: "com.apple.mail"
        ),
        config: config
    )
    try t.expectEqual(fromMail.destination, .browser(bundleID: "org.mozilla.firefox"))
    try t.expectEqual(fromMail.matchedRuleName, "Any GitHub -> Personal Firefox")
}

t.run("Built-in Apps (29 services), Figma exclusions, Zoom rewrite, loop prevention, run order") {
    try t.expectEqual(BuiltInAppsRegistry.all.count, 29)
    let engine = RuleEngine()
    var config = VaneConfig()
    config.primaryDestination = .browser(bundleID: "com.apple.Safari")
    config.builtInAppOverrides["figma"] = .app(bundleID: "com.figma.Desktop")
    config.builtInAppOverrides["zoom"] = .app(bundleID: "us.zoom.xos")

    let figmaDoc = engine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/design/abc123/Mockup")!),
        config: config
    )
    try t.expectEqual(figmaDoc.destination, .app(bundleID: "com.figma.Desktop"))
    try t.expectEqual(figmaDoc.finalURL.scheme, "figma")

    let figmaLogin = engine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/login")!),
        config: config
    )
    try t.expectEqual(figmaLogin.destination, .browser(bundleID: "com.apple.Safari"))

    let figmaLoop = engine.resolve(
        context: RouteContext(
            originalURL: URL(string: "https://www.figma.com/design/abc123/Mockup")!,
            sourceAppBundleID: "com.figma.Desktop"
        ),
        config: config
    )
    try t.expectEqual(figmaLoop.destination, .browser(bundleID: "com.apple.Safari"))

    let zoom = engine.resolve(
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
    let afterOrder = engine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/file/xyz/Test")!),
        config: config
    )
    try t.expectEqual(afterOrder.destination, .app(bundleID: "com.figma.Desktop"))
}

t.run("Self-routing loop prevention, Fn override, Screen-lock override") {
    let engine = RuleEngine()
    var config = VaneConfig()
    config.primaryDestination = .browser(bundleID: "dev.harshit.vane")
    let selfLoop = engine.resolve(context: RouteContext(originalURL: URL(string: "https://example.com")!), config: config)
    try t.expectEqual(selfLoop.destination, .prompt)

    config.primaryDestination = .prompt
    config.alternativeDestination = .browser(bundleID: "com.apple.Safari")
    config.prompt.skipWhenScreenLocked = true

    let fnDecision = engine.resolve(context: RouteContext(originalURL: URL(string: "https://example.com")!, isFnPressed: true), config: config)
    try t.expectEqual(fnDecision.destination, .browser(bundleID: "com.apple.Safari"))

    let lockDecision = engine.resolve(context: RouteContext(originalURL: URL(string: "https://example.com")!, isScreenLocked: true), config: config)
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

t.run("Force HTTPS (public vs localhost/LAN), Songlink, mailto strip") {
    try t.expectEqual(URLCleaner.upgradeToHTTPSIfAppropriate(URL(string: "http://example.com/page")!).absoluteString, "https://example.com/page")
    try t.expectEqual(URLCleaner.upgradeToHTTPSIfAppropriate(URL(string: "http://localhost:3000/app")!).absoluteString, "http://localhost:3000/app")
    try t.expectEqual(URLCleaner.upgradeToHTTPSIfAppropriate(URL(string: "http://192.168.1.10/admin")!).absoluteString, "http://192.168.1.10/admin")
    try t.expectEqual(URLCleaner.upgradeToHTTPSIfAppropriate(URL(string: "http://printer.local/")!).absoluteString, "http://printer.local/")

    let sp = URL(string: "https://open.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT")!
    let sl = URLCleaner.convertMusicURLToSonglink(sp)
    try t.expect(sl?.absoluteString.hasPrefix("https://song.link/") == true)
    try t.expectEqual(URLCleaner.stripMailtoPrefix("mailto:ada@example.com"), "ada@example.com")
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
}

t.run("Lazy JavaScriptCore URL transforms (success + custom scheme + error safety)") {
    let transformer = URLTransformer()
    let out = transformer.transform(
        url: URL(string: "https://x.com/user/status/1?foo=bar")!,
        script: "$.url.hostname = 'xcancel.com'; $.url.searchParams.delete('foo');"
    )
    try t.expect(out.errorMessage == nil)
    try t.expect(out.changed)
    try t.expectEqual(out.url.absoluteString, "https://xcancel.com/user/status/1")

    let containerOut = transformer.transform(
        url: URL(string: "https://docs.company.com/spec")!,
        script: "$.url = new URL('ext+container:name=Work&url=' + encodeURIComponent($.url.href));"
    )
    try t.expect(containerOut.errorMessage == nil)
    try t.expect(containerOut.url.absoluteString.hasPrefix("ext+container:name=Work"))

    let bad = transformer.transform(url: URL(string: "https://example.com")!, script: "const x = {{{;")
    try t.expect(bad.errorMessage != nil)
    try t.expectEqual(bad.url.absoluteString, "https://example.com")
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

    let engine = RuleEngine()
    let url = URL(string: "https://github.com/harshit/vane")!
    _ = engine.resolve(context: RouteContext(originalURL: url), config: reloaded.config)
    let decision = engine.resolve(context: RouteContext(originalURL: url), config: reloaded.config)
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
        { "name": "Partial Rule", "destination": { "copyURL": {} } }
      ],
      "shownBrowsers": [
        { "id": "stale-id-should-be-ignored", "destination": { "browser": { "bundleID": "com.google.Chrome", "profileDirectory": "Work" } } }
      ],
      "prompt": {},
      "extras": {},
      "advanced": { "hotkeys": {} }
    }
    """.data(using: .utf8)!

    let decoded = try JSONDecoder().decode(VaneConfig.self, from: minimalJSON)
    try t.expectEqual(decoded.schemaVersion, VaneConfig.currentSchemaVersion)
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

t.run("ConfigStore corrupt backup deduplication & HistoryStore clear-vs-record + lossy decoding") {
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

    // HistoryStore default lives in History/ subdirectory
    try t.expectEqual(HistoryStore.defaultHistoryURL.deletingLastPathComponent().lastPathComponent, "History")

    // HistoryStore lossy decoding keeps valid entries when one entry is corrupt
    let histDir = tmpDir.appendingPathComponent("History")
    let histURL = histDir.appendingPathComponent("history.json")
    try FileManager.default.createDirectory(at: histDir, withIntermediateDirectories: true)
    let goodEntry = RoutingLogEntry(
        originalURL: "https://example.com",
        finalURL: "https://example.com",
        sourceAppBundleID: "com.apple.mail",
        destinationKey: "browser:com.apple.Safari:",
        destinationDisplayName: "Safari",
        matchedRuleName: nil,
        trace: ["ok"],
        elapsedMicroseconds: 10
    )
    let goodData = try JSONEncoder().encode(goodEntry)
    let goodJSON = String(data: goodData, encoding: .utf8)!
    let mixedJSON = "[\(goodJSON), {\"corrupt\": true, \"missing_required\": 123}]"
    try Data(mixedJSON.utf8).write(to: histURL)

    let hs = HistoryStore(historyURL: histURL, loadPersisted: true)
    try t.expectEqual(hs.historyEntries().count, 1)
    try t.expectEqual(hs.historyEntries()[0].originalURL, "https://example.com")

    // Concurrent record vs clearHistory must never resurrect history.json after clearHistory returns
    let raceHistURL = histDir.appendingPathComponent("race-history.json")
    let raceStore = HistoryStore(historyURL: raceHistURL, loadPersisted: false)
    let group = DispatchGroup()
    for i in 0..<20 {
        group.enter()
        DispatchQueue.global().async {
            let e = RoutingLogEntry(
                originalURL: "https://example.com/\(i)",
                finalURL: "https://example.com/\(i)",
                sourceAppBundleID: nil,
                destinationKey: "prompt",
                destinationDisplayName: "Prompt",
                matchedRuleName: nil,
                trace: [],
                elapsedMicroseconds: 1
            )
            raceStore.record(e, persistToHistory: true)
            group.leave()
        }
    }
    group.wait()
    raceStore.flush()
    let persistedAfterRecords = HistoryStore(historyURL: raceHistURL, loadPersisted: true)
    try t.expectEqual(
        persistedAfterRecords.historyEntries().map(\.id),
        raceStore.historyEntries().map(\.id),
        "Persisted history snapshot must match latest in-memory generation"
    )
    raceStore.clearHistory()
    raceStore.flush()
    try t.expect(!FileManager.default.fileExists(atPath: raceHistURL.path), "history.json resurrected after clearHistory()")
    try t.expectEqual(raceStore.historyEntries().count, 0)

    // Verify 0600 permissions when written
    raceStore.record(goodEntry, persistToHistory: true)
    raceStore.flush()
    let attrs = try FileManager.default.attributesOfItem(atPath: raceHistURL.path)
    let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
    try t.expectEqual(perms, 0o600, "Expected 0600 permissions on history.json")

    // ConfigStore concurrent updates must not lose any updates
    let concCfgURL = tmpDir.appendingPathComponent("concurrent-config.json")
    let concStore = ConfigStore(configURL: concCfgURL)
    let ug = DispatchGroup()
    for i in 0..<25 {
        ug.enter()
        DispatchQueue.global().async {
            concStore.update { cfg in
                cfg.customAppPaths.append("/Applications/App\(i).app")
            }
            ug.leave()
        }
    }
    ug.wait()
    try t.expectEqual(concStore.config.customAppPaths.count, 25)
}

t.run("URLCleaner regression: non-destructive params, anchored hosts, encoding preservation, IPv4/IPv6, Songlink, mailto") {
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
    try t.expect(URLCleaner.isLocalOrPrivateHost("127.0.0.1"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("100.64.0.1"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("[::ffff:127.0.0.1]"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("[::1]"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("[fe80::1%en0]"))
    try t.expect(URLCleaner.isLocalOrPrivateHost("fd12:3456:789a::1"))
    try t.expect(!URLCleaner.isLocalOrPrivateHost("93.184.216.34"))

    // Songlink strips tracking params, handles play.spotify.com, does not double-encode `%`
    let spDirty = URL(string: "https://play.spotify.com/track/4cOdK2wGLETKBW3PvgPWqT?si=trackme")!
    let sl = URLCleaner.convertMusicURLToSonglink(spDirty)
    try t.expect(sl != nil)
    try t.expect(!sl!.absoluteString.contains("si=trackme"))
    let spIntl = URL(string: "https://open.spotify.com/intl-en/track/4cOdK2wGLETKBW3PvgPWqT?si=abc")!
    try t.expect(URLCleaner.convertMusicURLToSonglink(spIntl) != nil)

    // mailto cleanup strips query and percent-decodes
    try t.expectEqual(URLCleaner.stripMailtoPrefix("mailto:ada%2Blovelace@example.com?subject=Hello"), "ada+lovelace@example.com")
}

t.run("RuleEngine & BuiltInApps regression: afterBuiltInApps guards, case-insensitive IDs, scheme safety, hostname www, Zoom/Spotify/Notion/Teams") {
    let engine = RuleEngine()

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
    let afterLoop = engine.resolve(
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
    let figmaLocked = engine.resolve(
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
    let caseMatch = engine.resolve(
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
    let customOverride = engine.resolve(
        context: RouteContext(originalURL: URL(string: "https://www.figma.com/design/123/Test")!),
        config: customOverrideCfg,
        installedBundleIDs: ["com.example.MyFigmaWrapper"]
    )
    try t.expectEqual(customOverride.destination, .app(bundleID: "com.example.MyFigmaWrapper"))
    try t.expectEqual(customOverride.finalURL.scheme, "https")

    // Non-hierarchical scheme spoofing blocked
    let spoof = URL(string: "custom:foo?next=https://github.com/org/repo")!
    try t.expect(!engine.matches(matcher: URLMatcher(kind: .urlPrefix, pattern: "github.com/"), url: spoof))

    // Exact hostname must distinguish `www.`
    let wwwMatcher = URLMatcher(kind: .hostname, pattern: "example.com")
    try t.expect(engine.matches(matcher: wwwMatcher, url: URL(string: "https://example.com/a")!))
    try t.expect(!engine.matches(matcher: wwwMatcher, url: URL(string: "https://www.example.com/a")!))

    // cleanDomainToken strips :port/?query/#frag and rejects degenerate `*.`
    let portMatcher = URLMatcher(kind: .domain, pattern: "example.com:8443/path?x=1#top")
    try t.expect(engine.matches(matcher: portMatcher, url: URL(string: "https://sub.example.com/other")!))
    try t.expect(!engine.matches(matcher: URLMatcher(kind: .domain, pattern: "*."), url: URL(string: "https://example.com")!))

    // Empty-pattern matcher must not break sourceApps-only rule
    let srcRule = RoutingRule(
        name: "Slack Empty Matcher",
        destination: .browser(bundleID: "com.google.Chrome"),
        urlMatchers: [URLMatcher(kind: .domain, pattern: "   ")],
        sourceApps: ["com.tinyspeck.slackmacgap"]
    )
    try t.expect(engine.matches(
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
    // Reject leading-dash profileDirectory & non-HTTP URLs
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
            url: URL(string: "file:///etc/passwd")!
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

t.run("Pure-Swift QRCodeGenerator: square matrix, finder patterns, version scaling (V1..V20), EC L/M") {
    func verifyFinder(matrix: QRCodeMatrix, top: Int, left: Int) throws {
        for dr in 0..<7 {
            for dc in 0..<7 {
                let dist = max(abs(dr - 3), abs(dc - 3))
                let expected = (dist != 2)
                try t.expectEqual(matrix[top + dr, left + dc], expected, "Finder mismatch at (\(top + dr), \(left + dc))")
            }
        }
    }

    let shortQR = QRCodeGenerator.generate("https://x.co", errorCorrection: .medium)!
    try t.expectEqual(shortQR.version, 1)
    try t.expectEqual(shortQR.size, 21)
    try t.expectEqual(shortQR.totalSize, 29)
    try t.expectEqual(shortQR.modules.count, shortQR.size * shortQR.size)
    try verifyFinder(matrix: shortQR, top: 0, left: 0)
    try verifyFinder(matrix: shortQR, top: 0, left: shortQR.size - 7)
    try verifyFinder(matrix: shortQR, top: shortQR.size - 7, left: 0)
    // Quiet zone modules must be light
    try t.expect(!shortQR.isDark(paddedRow: 0, paddedCol: 0))
    try t.expect(!shortQR.isDark(paddedRow: shortQR.totalSize - 1, paddedCol: shortQR.totalSize - 1))

    // Medium URL (Version 2–4)
    let medQR = QRCodeGenerator.generate("https://github.com/apple/swift/pull/12345?utm_source=test", errorCorrection: .medium)!
    try t.expect(medQR.version >= 3)
    try t.expectEqual(medQR.size, medQR.version * 4 + 17)
    try verifyFinder(matrix: medQR, top: 0, left: 0)
    try verifyFinder(matrix: medQR, top: 0, left: medQR.size - 7)
    try verifyFinder(matrix: medQR, top: medQR.size - 7, left: 0)

    // Long URL (Version 10+ with version info blocks & multi-group RS blocks)
    let longURL = "https://example.com/path/" + String(repeating: "a", count: 240)
    let longQR = QRCodeGenerator.generate(longURL, errorCorrection: .medium)!
    try t.expect(longQR.version >= 10, "Expected V10+ for 265-byte URL, got V\(longQR.version)")
    try t.expectEqual(longQR.size, longQR.version * 4 + 17)
    try verifyFinder(matrix: longQR, top: 0, left: 0)
    try verifyFinder(matrix: longQR, top: 0, left: longQR.size - 7)
    try verifyFinder(matrix: longQR, top: longQR.size - 7, left: 0)

    // EC level L fits strictly more data than M at same version
    let lowQR = QRCodeGenerator.generate(longURL, errorCorrection: .low)!
    try t.expect(lowQR.version <= longQR.version)

    // Over-capacity payload returns nil cleanly
    let huge = String(repeating: "z", count: 1500)
    try t.expect(QRCodeGenerator.generate(huge, errorCorrection: .medium) == nil)
}

t.run("URLTransformer hardening: opaque scheme, lone %, userinfo, IPv6, searchParams, injection, isolation, timeout") {
    let transformer = URLTransformer(timeoutSeconds: 0.25, idleTTLSeconds: 0)

    // Unencoded opaque scheme with embedded `://` must NOT set _hasAuthority
    let opaque = transformer.transform(
        url: URL(string: "https://docs.example.com/spec")!,
        script: "$.url = new URL('ext+container:name=Work&url=https://docs.example.com/spec');"
    )
    try t.expect(opaque.errorMessage == nil)
    try t.expectEqual(opaque.url.absoluteString, "ext+container:name=Work&url=https://docs.example.com/spec")

    // Lone `%` must NOT throw URIError
    let lonePct = transformer.transform(
        url: URL(string: "https://example.com/search?q=100%&keep=1")!,
        script: "const q = $.url.searchParams.get('q'); $.url.pathname = '/ok'; if (q !== '100%') throw new Error('bad q:' + q);"
    )
    try t.expect(lonePct.errorMessage == nil, "Unexpected error: \(lonePct.errorMessage ?? "")")
    try t.expectEqual(lonePct.url.path, "/ok")

    // user:pass@ userinfo preservation
    let userinfo = transformer.transform(
        url: URL(string: "https://alice:s3cr3t@example.com:8443/app")!,
        script: "$.url.pathname = '/dashboard';"
    )
    try t.expect(userinfo.errorMessage == nil)
    try t.expectEqual(userinfo.url.absoluteString, "https://alice:s3cr3t@example.com:8443/dashboard")

    // IPv6 host setter `[::1]` and `[::1]:9090`
    let ipv6 = transformer.transform(
        url: URL(string: "http://example.com/api")!,
        script: "$.url.host = '[::1]'; if ($.url.hostname !== '[::1]' || $.url.port !== '') throw new Error('bad v6'); $.url.host = '[::1]:9090';"
    )
    try t.expect(ipv6.errorMessage == nil, "Unexpected error: \(ipv6.errorMessage ?? "")")
    try t.expectEqual(ipv6.url.absoluteString, "http://[::1]:9090/api")

    // Valueless query flag `?debug` + Symbol.iterator / .values() / .size / .sort()
    let params = transformer.transform(
        url: URL(string: "https://example.com/?z=2&debug&a=1")!,
        script: """
        const sp = $.url.searchParams;
        if (sp.size !== 3) throw new Error('bad size: ' + sp.size);
        const vals = Array.from(sp.values());
        if (vals.join(',') !== '2,,1') throw new Error('bad values: ' + vals);
        const pairs = [];
        for (const [k, v] of sp) pairs.push(k + ':' + v);
        if (pairs.length !== 3) throw new Error('bad iter');
        sp.sort();
        // trailing comment must not swallow return
        """
    )
    try t.expect(params.errorMessage == nil, "Unexpected error: \(params.errorMessage ?? "")")
    try t.expectEqual(params.url.absoluteString, "https://example.com/?a=1&debug&z=2")

    // `\u2028`, quotes, backslashes passed as arguments (no JS source injection)
    let injected = transformer.transform(
        url: URL(string: "https://example.com/?a=1")!,
        script: "if (sourceApp !== 'com.test\"\\\\\\u2028evil') throw new Error('mismatch'); $.url.pathname = '/safe';",
        sourceAppBundleID: "com.test\"\\\u{2028}evil"
    )
    try t.expect(injected.errorMessage == nil, "Unexpected error: \(injected.errorMessage ?? "")")
    try t.expectEqual(injected.url.path, "/safe")

    // Global & Object.prototype isolation between scripts
    let poison = transformer.transform(
        url: URL(string: "https://example.com/")!,
        script: "globalThis.leakedSecret = 'yes'; Object.prototype.pollutedFlag = true; $.url.pathname = '/poisoned';"
    )
    try t.expect(poison.errorMessage == nil)
    let check = transformer.transform(
        url: URL(string: "https://example.com/")!,
        script: "if (typeof globalThis.leakedSecret !== 'undefined' || ({}).pollutedFlag) { $.url.pathname = '/LEAKED'; } else { $.url.pathname = '/clean'; }"
    )
    try t.expect(check.errorMessage == nil)
    try t.expectEqual(check.url.path, "/clean")

    // Bounded busy-wait verifies timeout rejection AND clean self-healing recovery without leaking a spinning thread
    let hangTransformer = URLTransformer(timeoutSeconds: 0.05, idleTTLSeconds: 0)
    let start = DispatchTime.now().uptimeNanoseconds
    let timedOut = hangTransformer.transform(
        url: URL(string: "https://example.com/")!,
        script: "const end = Date.now() + 250; while (Date.now() < end) {}"
    )
    let elapsedMs = (DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
    try t.expect(timedOut.errorMessage != nil, "Expected timeout error for slow script")
    try t.expect(!timedOut.changed)
    try t.expect(elapsedMs < 1_000, "Timeout took too long: \(elapsedMs) ms")
    // Immediately while wedged, a second call fails fast
    let whileWedged = hangTransformer.transform(
        url: URL(string: "https://example.com/")!,
        script: "$.url.pathname = '/fast';"
    )
    try t.expect(whileWedged.errorMessage != nil, "Expected wedged error while slow script still runs")
    // Wait for bounded script to complete, then verify automatic self-healing
    Thread.sleep(forTimeInterval: 0.35)
    let recovered = hangTransformer.transform(
        url: URL(string: "https://example.com/")!,
        script: "$.url.pathname = '/healed';"
    )
    try t.expect(recovered.errorMessage == nil, "Expected self-heal after slow script finished: \(recovered.errorMessage ?? "")")
    try t.expectEqual(recovered.url.path, "/healed")
    hangTransformer.releaseIfUnused()

    // WHATWG URL setter normalization (pathname, hash, protocol, search)
    let norm = transformer.transform(
        url: URL(string: "https://example.com/old")!,
        script: """
        $.url.protocol = 'http';
        $.url.pathname = 'docs/guide';
        $.url.search = 'k=v';
        $.url.hash = 'section';
        """
    )
    try t.expect(norm.errorMessage == nil, "Unexpected norm error: \(norm.errorMessage ?? "")")
    try t.expectEqual(norm.url.absoluteString, "http://example.com/docs/guide?k=v#section")

    // Normal concurrent calls serialize cleanly without false "timed-out script" errors
    let concLock = NSLock()
    var concErrors: [String] = []
    DispatchQueue.concurrentPerform(iterations: 6) { idx in
        let res = transformer.transform(
            url: URL(string: "https://example.com/start")!,
            script: "$.url.pathname = '/worker-\(idx)';"
        )
        if let err = res.errorMessage {
            concLock.lock()
            concErrors.append(err)
            concLock.unlock()
        } else if res.url.path != "/worker-\(idx)" {
            concLock.lock()
            concErrors.append("wrong path \(res.url.path)")
            concLock.unlock()
        }
    }
    try t.expectEqual(concErrors, [], "Concurrent transforms failed: \(concErrors)")
}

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

t.run("AdvancedConfig legacy expandRedirectsAndShortURLs migration") {
    let dec = JSONDecoder()
    // Default legacy true (no custom shorteners) -> offline true, online false
    let d1 = try dec.decode(AdvancedConfig.self, from: Data(#"{"expandRedirectsAndShortURLs":true}"#.utf8))
    try t.expectEqual(d1.unwrapRedirectsOffline, true)
    try t.expectEqual(d1.expandShortURLsOnline, false)

    // Explicit legacy false -> both false
    let d2 = try dec.decode(AdvancedConfig.self, from: Data(#"{"expandRedirectsAndShortURLs":false}"#.utf8))
    try t.expectEqual(d2.unwrapRedirectsOffline, false)
    try t.expectEqual(d2.expandShortURLsOnline, false)

    // Legacy true + custom shorteners -> both true
    let d3 = try dec.decode(AdvancedConfig.self, from: Data(#"{"expandRedirectsAndShortURLs":true,"customShortenerDomains":["go.corp"]}"#.utf8))
    try t.expectEqual(d3.unwrapRedirectsOffline, true)
    try t.expectEqual(d3.expandShortURLsOnline, true)

    // Re-encoding must NOT emit legacy key
    let encoded = String(data: try JSONEncoder().encode(d1), encoding: .utf8)!
    try t.expect(!encoded.contains("expandRedirectsAndShortURLs"))
    try t.expect(encoded.contains("unwrapRedirectsOffline"))
    try t.expect(encoded.contains("expandShortURLsOnline"))
}

t.run("Built-in app browser override applies even when clicked from native desktop app") {
    let engine = RuleEngine()
    var cfg = VaneConfig()
    cfg.builtInAppOverrides["figma"] = .browser(bundleID: "com.google.Chrome", profileDirectory: "Profile 1", isPrivate: false)

    let fromFigmaToBrowser = engine.resolve(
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
    let fromFigmaToNative = engine.resolve(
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
        if cfg.advanced.storeHistory {
            reloadedFlag = true
            sem.signal()
        }
    }
    store.startWatching()
    defer { store.stopWatching() }

    // Perform an IN-PLACE truncate+write (same inode, not atomic rename)
    var updated = VaneConfig()
    updated.advanced.storeHistory = true
    let data = try JSONEncoder().encode(updated)
    let fh = try FileHandle(forWritingTo: cfgURL)
    try fh.truncate(atOffset: 0)
    try fh.write(contentsOf: data)
    try fh.close()

    let res = sem.wait(timeout: .now() + 2.0)
    try t.expect(res == .success && reloadedFlag, "Expected kqueue file watcher to catch in-place edit")
}

t.run("QRCodeGenerator Vision barcode round-trip decode (V1, V4, V10, UTF-8)") {
    let payloads = [
        "https://x.co",
        "https://github.com/harshit97/vane?tab=readme",
        "https://example.com/path/" + String(repeating: "a", count: 220),
        "https://example.com/café/🚀"
    ]
    for payload in payloads {
        guard let matrix = QRCodeGenerator.generate(payload, errorCorrection: .medium) else {
            throw MiniTestRunner.TestFailure(message: "Failed to encode QR for \(payload)")
        }
        let scale = 6
        let dim = matrix.totalSize * scale
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let ctx = CGContext(
            data: nil,
            width: dim,
            height: dim,
            bitsPerComponent: 8,
            bytesPerRow: dim,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            throw MiniTestRunner.TestFailure(message: "Failed to create CGContext")
        }
        ctx.setFillColor(gray: 1.0, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: dim, height: dim))
        ctx.setFillColor(gray: 0.0, alpha: 1.0)
        for r in 0..<matrix.totalSize {
            for c in 0..<matrix.totalSize where matrix.isDark(paddedRow: r, paddedCol: c) {
                let y = dim - (r + 1) * scale
                ctx.fill(CGRect(x: c * scale, y: y, width: scale, height: scale))
            }
        }
        guard let cgImage = ctx.makeImage() else {
            throw MiniTestRunner.TestFailure(message: "Failed to create CGImage")
        }
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        let decoded = request.results?.first?.payloadStringValue
        try t.expectEqual(decoded, payload, "Vision QR round-trip mismatch")
    }
}

t.run("RegexCache LRU eviction & BuiltInAppsRegistry indexed lookup") {
    let cache = RegexCache(maxCapacity: 3)
    _ = cache.regex(for: "aaa")
    _ = cache.regex(for: "bbb")
    _ = cache.regex(for: "ccc")
    // Touch "aaa" so "bbb" becomes least-recently-used
    _ = cache.regex(for: "aaa")
    // Insert "ddd" -> should evict "bbb" only, keeping "aaa", "ccc", "ddd"
    _ = cache.regex(for: "ddd")
    if case .success(let re) = cache.regex(for: "aaa") {
        try t.expectEqual(re.pattern, "aaa")
    } else {
        throw MiniTestRunner.TestFailure(message: "Expected valid regex for aaa")
    }

    try t.expectEqual(BuiltInAppsRegistry.definition(for: "figma")?.name, "Figma")
    try t.expectEqual(BuiltInAppsRegistry.definition(for: "nonexistent"), nil)
    let figmaCandidates = BuiltInAppsRegistry.candidateDefinitions(for: URL(string: "https://www.figma.com/design/abc/Test")!)
    try t.expect(figmaCandidates.contains(where: { $0.id == "figma" }))
    let emptyCandidates = BuiltInAppsRegistry.candidateDefinitions(for: URL(string: "https://totally-unknown.example.org/foo")!)
    try t.expectEqual(emptyCandidates.count, 0)
}

t.finish()
