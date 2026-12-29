import AppKit
import Foundation
import VaneCore

@MainActor
public final class BrowserService {
    public private(set) var discoveredBrowsers: [DiscoveredBrowser] = []
    public private(set) var catalog: [BrowserTargetItem] = []
    public private(set) var installedBundleIDs: Set<String> = []

    /// Memory-disciplined icon cache: stores downscaled 64x64pt thumbnails instead of full 1024px ICNS.
    private var iconCache: [String: NSImage] = [:]
    private let selfBundleID: String

    public init(selfBundleID: String = Bundle.main.bundleIdentifier ?? "dev.harshit.vane") {
        self.selfBundleID = selfBundleID
    }

    /// Known other browser-picker / router bundle IDs excluded from default-visible list.
    private static let excludedPickerBundleIDs: Set<String> = [
        "com.sindresorhus.velja",
        "net.kassett.finicky",
        "com.browserosaurus",
        "com.alexstrnik.browserino",
        "com.choosyosx.choosy",
        "app.linkrouter.linkrouter",
        "com.adityarajsingh.switchboard",
        "in.sreerams.chowser",
        "com.apple.launchpad.launcher"
    ]

    public func refresh(customAppPaths: [String] = []) {
        autoreleasepool {
            refreshUnlocked(customAppPaths: customAppPaths)
        }
    }

    private func refreshUnlocked(customAppPaths: [String]) {
        let probeURL = URL(string: "https://example.com")!
        let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: probeURL)

        var seen = Set<String>()
        var found: [DiscoveredBrowser] = []

        for appURL in appURLs {
            guard let bundle = Bundle(url: appURL),
                  let bundleID = bundle.bundleIdentifier,
                  bundleID.lowercased() != selfBundleID.lowercased(),
                  !Self.excludedPickerBundleIDs.contains(bundleID.lowercased()),
                  !seen.contains(bundleID.lowercased()) else {
                continue
            }
            seen.insert(bundleID.lowercased())

            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent

            let spec = BrowserDiscovery.spec(for: bundleID)
            let profiles = BrowserDiscovery.discoverProfiles(for: bundleID)

            found.append(DiscoveredBrowser(
                bundleID: bundleID,
                name: name,
                appURL: appURL,
                family: spec?.family ?? .other,
                supportsProfiles: spec?.dataDirectoryRelativePath != nil,
                supportsPrivateMode: spec?.privateFlag != nil,
                privateFlag: spec?.privateFlag,
                profiles: profiles
            ))
        }

        // Stable alphabetical order with Safari/Chrome/Helium/Firefox naturally clean
        found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        discoveredBrowsers = found

        // Custom apps added by the user (e.g. Safari PWAs, Unite wrappers, desktop apps)
        var seenCustom = Set<String>()
        var customTuples: [(bundleID: String, name: String, url: URL)] = []
        for path in customAppPaths {
            let appURL = URL(fileURLWithPath: path)
            guard let bundle = Bundle(url: appURL),
                  let bundleID = bundle.bundleIdentifier,
                  bundleID.lowercased() != selfBundleID.lowercased(),
                  seenCustom.insert(bundleID.lowercased()).inserted else { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            customTuples.append((bundleID: bundleID, name: name, url: appURL))
        }

        catalog = BrowserDiscovery.buildCatalog(from: found, customApps: customTuples)

        // Index installed built-in desktop apps too
        var allInstalled = Set(found.map(\.bundleID))
        for def in BuiltInAppsRegistry.all {
            for bid in def.candidateBundleIDs {
                if NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) != nil {
                    allInstalled.insert(bid)
                }
            }
        }
        installedBundleIDs = allInstalled
    }

    /// Reconciles config.shownBrowsers with the discovered catalog, preserving user order & shortcuts.
    public func reconciledShownBrowsers(config: VaneConfig) -> [ShownBrowserEntry] {
        var result = config.shownBrowsers.filter { entry in
            catalog.contains(where: { $0.id == entry.id })
        }
        let existingIDs = Set(result.map(\.id))
        let isFresh = result.isEmpty

        for item in catalog where !existingIDs.contains(item.id) {
            // On first run, auto-enable recognized real browsers (non-private, base entry);
            // non-browser apps that register http (like ChatGPT, IDE helpers) stay unchecked until enabled.
            let isKnownBrowser: Bool = {
                guard let bid = item.destination.targetBundleID else { return false }
                return BrowserDiscovery.spec(for: bid) != nil
            }()
            let defaultVisible = isFresh && !item.isPrivate && item.profile == nil && isKnownBrowser
            result.append(ShownBrowserEntry(
                destination: item.destination,
                visible: defaultVisible,
                shortcutKey: nil,
                customName: nil
            ))
        }
        return result
    }

    public func visibleTargets(config: VaneConfig) -> [(entry: ShownBrowserEntry, item: BrowserTargetItem)] {
        let entries = reconciledShownBrowsers(config: config)
        let lookup = Dictionary(catalog.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var out: [(ShownBrowserEntry, BrowserTargetItem)] = []
        for entry in entries where entry.visible {
            if let item = lookup[entry.id] {
                out.append((entry, item))
            }
        }
        // Fallback: if user hid everything, show all base browsers so picker is never empty
        if out.isEmpty {
            for item in catalog where !item.isPrivate && item.profile == nil {
                out.append((ShownBrowserEntry(destination: item.destination, visible: true), item))
            }
        }
        return out
    }

    public func displayName(for destination: Destination) -> String {
        switch destination {
        case .prompt:
            return "Prompt"
        case .copyURL:
            return "Copy URL"
        case .shortcut(let name):
            return "Shortcut: \(name)"
        case .browser, .app:
            if let item = catalog.first(where: { $0.destination == destination }) {
                return item.displayName
            }
            if let bid = destination.targetBundleID,
               let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                return url.deletingPathExtension().lastPathComponent
            }
            return destination.targetBundleID ?? destination.idKey
        }
    }

    public func appURL(for bundleID: String) -> URL? {
        if let found = discoveredBrowsers.first(where: { $0.bundleID.lowercased() == bundleID.lowercased() }) {
            return found.appURL
        }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    public func fallbackBrowserAppURL() -> URL? {
        if let known = discoveredBrowsers.first(where: { BrowserDiscovery.spec(for: $0.bundleID) != nil }) {
            return known.appURL
        }
        return discoveredBrowsers.first?.appURL
    }

    /// Returns a compact, cached icon (downscaled to max 56x56pt @2x to stay memory-minimal).
    public func icon(for destination: Destination, size: CGFloat = 48, showProfileBadge: Bool = true) -> NSImage {
        let key = "\(destination.idKey)@\(Int(size)):\(showProfileBadge)"
        if let cached = iconCache[key] {
            return cached
        }

        let baseImage: NSImage
        switch destination {
        case .prompt:
            baseImage = NSImage(systemSymbolName: "list.bullet", accessibilityDescription: "Prompt")
                ?? NSImage(size: NSSize(width: size, height: size))
        case .copyURL:
            baseImage = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy URL")
                ?? NSImage(size: NSSize(width: size, height: size))
        case .shortcut:
            baseImage = NSImage(systemSymbolName: "square.stack.3d.up.fill", accessibilityDescription: "Shortcut")
                ?? NSImage(size: NSSize(width: size, height: size))
        case .browser(let bundleID, _, _), .app(let bundleID):
            if let url = appURL(for: bundleID) {
                baseImage = NSWorkspace.shared.icon(forFile: url.path)
            } else {
                baseImage = NSImage(systemSymbolName: "globe", accessibilityDescription: "Browser")
                    ?? NSImage(size: NSSize(width: size, height: size))
            }
        }

        let targetItem = catalog.first(where: { $0.destination == destination })
        let rendered = renderThumbnail(
            baseImage,
            size: size,
            profile: showProfileBadge ? targetItem?.profile : nil,
            isPrivate: destination.isPrivate
        )

        if iconCache.count > 128 {
            iconCache.removeAll(keepingCapacity: true)
        }
        iconCache[key] = rendered
        return rendered
    }

    public func clearIconCache() {
        iconCache.removeAll()
    }

    /// Rasterizes into a single compact 2x NSBitmapImageRep so the original 1024x1024 ICNS NSImage
    /// is released immediately instead of retained inside a drawingHandler closure.
    private func renderThumbnail(
        _ source: NSImage,
        size: CGFloat,
        profile: BrowserProfileInfo?,
        isPrivate: Bool
    ) -> NSImage {
        let scale: CGFloat = 2.0
        let pixelDim = max(16, Int(ceil(size * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDim,
            pixelsHigh: pixelDim,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return source
        }
        rep.size = NSSize(width: size, height: size)

        let rect = NSRect(origin: .zero, size: NSSize(width: size, height: size))
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            source.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)

            // Optional profile badge (bottom-right)
            if let profile = profile {
                let badgeSize = max(14, round(size * 0.40))
                let badgeRect = NSRect(
                    x: rect.maxX - badgeSize,
                    y: rect.minY,
                    width: badgeSize,
                    height: badgeSize
                )
                let path = NSBezierPath(ovalIn: badgeRect)
                if let avatarPath = profile.avatarPath, let avatarImg = NSImage(contentsOfFile: avatarPath) {
                    NSGraphicsContext.saveGraphicsState()
                    path.addClip()
                    avatarImg.draw(in: badgeRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                    NSGraphicsContext.restoreGraphicsState()
                    NSColor.white.setStroke()
                    path.lineWidth = 1.2
                    path.stroke()
                } else {
                    NSColor.systemIndigo.setFill()
                    path.fill()
                    NSColor.white.setStroke()
                    path.lineWidth = 1.2
                    path.stroke()

                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: NSFont.systemFont(ofSize: max(8, badgeSize * 0.48), weight: .bold),
                        .foregroundColor: NSColor.white
                    ]
                    let text = NSAttributedString(string: profile.initials, attributes: attrs)
                    let textSize = text.size()
                    let textRect = NSRect(
                        x: badgeRect.midX - textSize.width / 2,
                        y: badgeRect.midY - textSize.height / 2,
                        width: textSize.width,
                        height: textSize.height
                    )
                    text.draw(in: textRect)
                }
            } else if isPrivate {
                let badgeSize = max(14, round(size * 0.40))
                let badgeRect = NSRect(
                    x: rect.maxX - badgeSize,
                    y: rect.minY,
                    width: badgeSize,
                    height: badgeSize
                )
                let path = NSBezierPath(ovalIn: badgeRect)
                NSColor(calibratedWhite: 0.16, alpha: 0.95).setFill()
                path.fill()
                NSColor.white.withAlphaComponent(0.9).setStroke()
                path.lineWidth = 1.1
                path.stroke()

                if let sym = NSImage(systemSymbolName: "eyeglasses", accessibilityDescription: "Private")?
                    .withSymbolConfiguration(.init(pointSize: badgeSize * 0.46, weight: .semibold)) {
                    let tinted = Self.tintImage(sym, color: .white)
                    let symSize = tinted.size
                    let symRect = NSRect(
                        x: badgeRect.midX - symSize.width / 2,
                        y: badgeRect.midY - symSize.height / 2,
                        width: symSize.width,
                        height: symSize.height
                    )
                    tinted.draw(in: symRect)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: NSSize(width: size, height: size))
        out.addRepresentation(rep)
        return out
    }

    private static func tintImage(_ image: NSImage, color: NSColor) -> NSImage {
        let copy = image.copy() as! NSImage
        copy.lockFocus()
        color.set()
        NSRect(origin: .zero, size: copy.size).fill(using: .sourceAtop)
        copy.unlockFocus()
        return copy
    }

    // MARK: - Default Browser Status

    public func isDefaultBrowser() -> Bool {
        guard let url = URL(string: "https://example.com"),
              let defaultAppURL = NSWorkspace.shared.urlForApplication(toOpen: url),
              let bid = Bundle(url: defaultAppURL)?.bundleIdentifier else {
            return false
        }
        return bid.lowercased() == selfBundleID.lowercased()
    }

    public func requestSetAsDefaultBrowser(completion: @escaping (Error?) -> Void) {
        let appURL = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "http") { error in
            if let error = error {
                DispatchQueue.main.async { completion(error) }
                return
            }
            NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "https") { error2 in
                DispatchQueue.main.async { completion(error2) }
            }
        }
    }
}
