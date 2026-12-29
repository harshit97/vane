import AppKit
import Foundation
import ImageIO
import VaneCore

@MainActor
public final class BrowserService {
    public private(set) var discoveredBrowsers: [DiscoveredBrowser] = []
    public private(set) var catalog: [BrowserTargetItem] = []
    public private(set) var installedBundleIDs: Set<String> = []

    /// Pre-indexed O(1) lookup tables rebuilt on every refresh.
    private var catalogByDestination: [Destination: BrowserTargetItem] = [:]
    private var appURLByBundleID: [String: URL] = [:]

    /// Bounded icon cache storing compact thumbnails instead of full 1024px ICNS.
    private let iconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        return cache
    }()
    private let selfBundleID: String
    private var isRefreshingInBackground: Bool = false

    public init(selfBundleID: String = Bundle.main.bundleIdentifier ?? "dev.harshit.vane") {
        self.selfBundleID = selfBundleID
    }

    /// Known other browser-picker / router bundle IDs excluded from default-visible list.
    nonisolated private static let excludedPickerBundleIDs: Set<String> = [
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

    private struct DiscoverySnapshot: Sendable {
        let discovered: [DiscoveredBrowser]
        let catalog: [BrowserTargetItem]
        let installedBundleIDs: Set<String>
        let catalogByDestination: [Destination: BrowserTargetItem]
        let appURLByBundleID: [String: URL]
    }

    public func refresh(customAppPaths: [String] = []) {
        autoreleasepool {
            let snapshot = Self.scanInstalledBrowsers(
                customAppPaths: customAppPaths,
                selfBundleID: selfBundleID
            )
            apply(snapshot)
        }
    }

    /// Runs browser/profile discovery off the main thread and updates cached indexes on MainActor.
    public func refreshInBackground(customAppPaths: [String] = [], completion: (() -> Void)? = nil) {
        guard !isRefreshingInBackground else { return }
        isRefreshingInBackground = true
        let selfID = selfBundleID
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snapshot = autoreleasepool {
                Self.scanInstalledBrowsers(customAppPaths: customAppPaths, selfBundleID: selfID)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRefreshingInBackground = false
                self.apply(snapshot)
                completion?()
            }
        }
    }

    private func apply(_ snapshot: DiscoverySnapshot) {
        discoveredBrowsers = snapshot.discovered
        catalog = snapshot.catalog
        installedBundleIDs = snapshot.installedBundleIDs
        catalogByDestination = snapshot.catalogByDestination
        appURLByBundleID = snapshot.appURLByBundleID
    }

    nonisolated private static func scanInstalledBrowsers(
        customAppPaths: [String],
        selfBundleID: String
    ) -> DiscoverySnapshot {
        let probeURL = URL(string: "https://example.com")!
        let appURLs = NSWorkspace.shared.urlsForApplications(toOpen: probeURL)

        var seen = Set<String>()
        var found: [DiscoveredBrowser] = []
        var urlByBundleID: [String: URL] = [:]

        for appURL in appURLs {
            guard let bundle = Bundle(url: appURL),
                  let bundleID = bundle.bundleIdentifier,
                  bundleID.lowercased() != selfBundleID.lowercased(),
                  !excludedPickerBundleIDs.contains(bundleID.lowercased()),
                  seen.insert(bundleID.lowercased()).inserted else {
                continue
            }

            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent

            let spec = BrowserDiscovery.spec(for: bundleID)
            let profiles = BrowserDiscovery.discoverProfiles(for: bundleID)

            urlByBundleID[bundleID.lowercased()] = appURL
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
            urlByBundleID[bundleID.lowercased()] = appURL
            customTuples.append((bundleID: bundleID, name: name, url: appURL))
        }

        let catalog = BrowserDiscovery.buildCatalog(from: found, customApps: customTuples)

        var byDest: [Destination: BrowserTargetItem] = [:]
        byDest.reserveCapacity(catalog.count)
        for item in catalog {
            if byDest[item.destination] == nil {
                byDest[item.destination] = item
            }
        }

        // Index installed built-in desktop apps too
        var allInstalled = Set(found.map(\.bundleID))
        for def in BuiltInAppsRegistry.all {
            for bid in def.candidateBundleIDs {
                let lower = bid.lowercased()
                if let cached = urlByBundleID[lower] {
                    _ = cached
                    allInstalled.insert(bid)
                } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                    urlByBundleID[lower] = url
                    allInstalled.insert(bid)
                }
            }
        }

        return DiscoverySnapshot(
            discovered: found,
            catalog: catalog,
            installedBundleIDs: allInstalled,
            catalogByDestination: byDest,
            appURLByBundleID: urlByBundleID
        )
    }

    /// Reconciles config.shownBrowsers with the discovered catalog, preserving user order,
    /// shortcuts, and temporarily absent/uninstalled entries (so syncing or browser updates never lose config).
    public func reconciledShownBrowsers(config: VaneConfig) -> [ShownBrowserEntry] {
        var result = config.shownBrowsers
        let existingIDs = Set(result.map(\.id))
        let hasInstalledEntries = result.contains { catalogByDestination[$0.destination] != nil }
        let isFresh = !hasInstalledEntries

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
        var out: [(ShownBrowserEntry, BrowserTargetItem)] = []
        for entry in entries where entry.visible {
            if let item = catalogByDestination[entry.destination] {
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
            if let item = catalogByDestination[destination] {
                return item.displayName
            }
            if let bid = destination.targetBundleID,
               let url = appURL(for: bid) {
                return url.deletingPathExtension().lastPathComponent
            }
            return destination.targetBundleID ?? destination.idKey
        }
    }

    public func appURL(for bundleID: String) -> URL? {
        let key = bundleID.lowercased()
        if let cached = appURLByBundleID[key] {
            return cached
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            appURLByBundleID[key] = url
            return url
        }
        return nil
    }

    public func fallbackBrowserAppURL() -> URL? {
        if let known = discoveredBrowsers.first(where: { BrowserDiscovery.spec(for: $0.bundleID) != nil }) {
            return known.appURL
        }
        return discoveredBrowsers.first?.appURL
    }

    /// Returns a compact, cached icon (bounded NSCache, skips bitmap rasterization for SF Symbols).
    public func icon(for destination: Destination, size: CGFloat = 48, showProfileBadge: Bool = true) -> NSImage {
        autoreleasepool {
            let key = "\(destination.idKey)@\(Int(size)):\(showProfileBadge)" as NSString
            if let cached = iconCache.object(forKey: key) {
                return cached
            }

            let rendered: NSImage
            switch destination {
            case .prompt:
                rendered = Self.makeSymbolImage(name: "list.bullet", accessibility: "Prompt", size: size)
            case .copyURL:
                rendered = Self.makeSymbolImage(name: "doc.on.doc", accessibility: "Copy URL", size: size)
            case .shortcut:
                rendered = Self.makeSymbolImage(name: "square.stack.3d.up.fill", accessibility: "Shortcut", size: size)
            case .browser(let bundleID, _, _), .app(let bundleID):
                let targetItem = catalogByDestination[destination]
                let profile = showProfileBadge ? targetItem?.profile : nil
                let isPrivate = destination.isPrivate

                if let url = appURL(for: bundleID) {
                    let baseImage = NSWorkspace.shared.icon(forFile: url.path)
                    rendered = renderThumbnail(
                        baseImage,
                        size: size,
                        profile: profile,
                        isPrivate: isPrivate
                    )
                } else if profile == nil && !isPrivate {
                    rendered = Self.makeSymbolImage(name: "globe", accessibility: "Browser", size: size)
                } else {
                    let baseImage = Self.makeSymbolImage(name: "globe", accessibility: "Browser", size: size)
                    rendered = renderThumbnail(
                        baseImage,
                        size: size,
                        profile: profile,
                        isPrivate: isPrivate
                    )
                }
            }

            iconCache.setObject(rendered, forKey: key)
            return rendered
        }
    }

    public func clearIconCache() {
        iconCache.removeAllObjects()
    }

    private static func makeSymbolImage(name: String, accessibility: String, size: CGFloat) -> NSImage {
        if let sym = NSImage(systemSymbolName: name, accessibilityDescription: accessibility)?
            .withSymbolConfiguration(.init(pointSize: max(12, size * 0.72), weight: .regular)) {
            sym.isTemplate = true
            return sym
        }
        return NSImage(size: NSSize(width: size, height: size))
    }

    /// Downsamples a profile avatar file directly to exact badge pixels via ImageIO.
    private static func loadAvatarThumbnail(atPath path: String, maxPixelSize: Int) -> CGImage? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(16, maxPixelSize),
            kCGImageSourceShouldCacheImmediately: false
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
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
                let avatarMaxPx = max(24, Int(ceil(badgeSize * scale)))
                if let avatarPath = profile.avatarPath,
                   let avatarCG = Self.loadAvatarThumbnail(atPath: avatarPath, maxPixelSize: avatarMaxPx) {
                    NSGraphicsContext.saveGraphicsState()
                    path.addClip()
                    ctx.cgContext.draw(avatarCG, in: badgeRect)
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
                    .withSymbolConfiguration(
                        NSImage.SymbolConfiguration(pointSize: badgeSize * 0.46, weight: .semibold)
                            .applying(.init(paletteColors: [.white]))
                    ) {
                    let symSize = sym.size
                    let symRect = NSRect(
                        x: badgeRect.midX - symSize.width / 2,
                        y: badgeRect.midY - symSize.height / 2,
                        width: symSize.width,
                        height: symSize.height
                    )
                    sym.draw(in: symRect)
                }
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        let out = NSImage(size: NSSize(width: size, height: size))
        out.addRepresentation(rep)
        return out
    }

    // MARK: - Default Browser Status

    public func isDefaultBrowser() -> Bool {
        for probe in ["http://example.com", "https://example.com"] {
            guard let url = URL(string: probe),
                  let defaultAppURL = NSWorkspace.shared.urlForApplication(toOpen: url),
                  let bid = Bundle(url: defaultAppURL)?.bundleIdentifier,
                  bid.lowercased() == selfBundleID.lowercased() else {
                return false
            }
        }
        return true
    }

    public func requestSetAsDefaultBrowser(completion: @escaping (Error?) -> Void) {
        let appURL = Bundle.main.bundleURL
        NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "http") { error in
            if let error {
                NSLog("Vane failed to set default handler for http://: %@", error.localizedDescription)
                DispatchQueue.main.async { completion(error) }
                return
            }
            NSWorkspace.shared.setDefaultApplication(at: appURL, toOpenURLsWithScheme: "https") { error2 in
                if let error2 {
                    NSLog("Vane failed to set default handler for https://: %@", error2.localizedDescription)
                }
                DispatchQueue.main.async { completion(error2) }
            }
        }
    }
}
