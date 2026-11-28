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
        ["--profile-directory=Profile 1", "https://example.com"]
    )
    try t.expectEqual(
        BrowserDiscovery.launchArguments(
            for: .browser(bundleID: "com.microsoft.edgemac", profileDirectory: nil, isPrivate: true),
            url: URL(string: "https://example.com")!
        ),
        ["--inprivate", "https://example.com"]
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

t.finish()
