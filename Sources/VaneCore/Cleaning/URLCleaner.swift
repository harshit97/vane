import Darwin
import Foundation

public struct URLCleaner: Sendable {

    // MARK: - 200+ Tracking Query Parameters (Exact + Prefix)

    private static let globalTrackingParamList = """
    utm_source utm_medium utm_campaign utm_term utm_content utm_id utm_source_platform
    utm_creative_format utm_marketing_tactic utm_cid utm_reader utm_referrer utm_name
    utm_social utm_social-type utm_brand utm_pubreferrer utm_swu utm_viz_id utm_expid
    gclid gclsrc gbraid wbraid dclid _ga _gl _gac gad_source gad_campaignid srsltid
    gs_lcrp sca_esv iflsig
    fbclid fb_action_ids fb_action_types fb_ref fb_source fb_comment_id
    action_object_map action_type_map action_ref_map mibextid sfnsn igsh igshid
    ig_rid ig_mid ig_cache_key msclkid cvid ocid li_fat_id lipi licu
    trackingid midtoken midsig originalreferer originalsubdomain rcm e_t refid
    twclid ttclid tt_medium tt_content tt_from epik pin_unauth sccid sc_cid rdt_cid
    share_id _hsenc _hsmi hsctatracking hsa_acc hsa_cam hsa_grp hsa_ad hsa_src
    hsa_tgt hsa_kw hsa_mt hsa_net hsa_ver hsa_la hsa_ol hsa_rr mc_cid mc_eid mkt_tok
    _kx vero_id vero_conv oly_enc_id oly_anon_id rb_clickid s_cid wickedid
    wickedsource irclickid irgwc mpid yclid _openstat ymclid mtm_source mtm_medium
    mtm_campaign mtm_keyword mtm_content mtm_cid mtm_group mtm_placement pk_source
    pk_medium pk_campaign pk_kwd pk_content pk_cid piwik_campaign piwik_kwd
    piwik_keyword matomo_campaign matomo_keyword matomo_source matomo_medium
    matomo_content matomo_cid matomo_group matomo_placement at_medium at_campaign
    at_custom1 at_custom2 at_custom3 at_custom4 at_creation at_variant at_format
    at_general_placement at_detail_placement at_ptr_name at_link at_link_id
    at_link_type at_link_origin at_campaign_type cmpid cid icid ncid ocmp
    sc_campaign sc_channel sc_content sc_medium sc_outcome sc_geo sc_country
    elqtrackid elqtrack elq elqaid elqat elqcampaignid sfmc_id sfmc_activityid
    sfmc_sub jb mid et_rid et_cid spjobid spmailingid spreportid spuserid
    stm_source stm_medium stm_campaign stm_term stm_content cm_mmc cm_mmca1
    cm_mmca2 cm_mmca3 cm_lm cm_sp cm_re wt.mc_id wt.mc_ev wt.srch wt.tsrc wt.z_ric
    intcmp int_cmp intcid int_source int_medium int_campaign ad_id adset_id
    campaign_id ad_name adset_name campaign_name clickid click_id aff_id
    affiliate_id aff_sub subid partner_id ref_src ref_url referrer source_caller
    __s __hssc __hstc __hsfp hsformtracking guccounter guce_referrer
    guce_referrer_sig nb nb_sb_ss crid sprefix dib dib_tag pf_rd_r pf_rd_p pf_rd_m
    pf_rd_s pf_rd_t pf_rd_i pd_rd_r pd_rd_w pd_rd_wg pd_rd_i
    content-id ref_ sp_csd sp_atk sp_la ml_subscriber ml_subscriber_hash
    ck_subscriber_id bsft_clkid bsft_uid bsft_eid bsft_aaid bsft_ek bsft_lx
    bsft_tv bsft_mime_type ito itc itid ns_mchannel ns_source ns_campaign
    ns_linkname ns_fee zanpid awc cjevent cjdata nr_email_referer trk_contact
    trk_msg trk_module trk_sid gdfms gdftrk gdffi _ke k_clickid ef_id s_kwcid
    al_applink_data app_clickref share_source share_medium
    share_token __tn__ eid epa cft hc_ref fref ref_type rcid scid t_id vgo_ee
    wprov wt_mc xtor xtref y_b_m ysclid
    """

    public static let globalTrackingParams: Set<String> = Set(
        globalTrackingParamList.split(whereSeparator: \.isWhitespace).map(String.init)
    )

    public static let trackingPrefixes: [String] = [
        "utm_", "mtm_", "hsa_", "oly_", "bsft_", "pd_rd_", "pf_rd_"
    ]

    /// Site-specific tracking parameters stripped only on matching host suffixes.
    public static let siteSpecificTrackingParams: [(hostSuffix: String, params: Set<String>)] = [
        ("google.", ["ei", "oq", "aqs", "ved", "gs_l", "sxsrf", "sourceid", "uact", "bih", "biw"]),
        ("linkedin.com", ["trk", "trkinfo"]),
        ("youtube.com", ["si", "pp", "feature", "ab_channel", "kw"]),
        ("youtu.be", ["si", "feature"]),
        ("x.com", ["s", "t", "cxt", "cn", "ref_src", "ref_url"]),
        ("twitter.com", ["s", "t", "cxt", "cn", "ref_src", "ref_url"]),
        ("spotify.com", ["si", "nd", "context", "pt", "dl_branch"]),
        ("tiktok.com", ["_r", "_t", "is_from_webapp", "sender_device", "sender_web_id", "u_code", "checksum", "sec_uid", "sec_user_id", "share_app_id", "share_item_id"]),
        ("reddit.com", ["share_id", "rdt", "context", "ref", "ref_source", "st", "sh"]),
        ("amazon.", ["ref", "tag", "qid", "sr", "keywords", "psc", "th", "smid", "linkcode", "linkid", "camp", "creative", "creativeasin", "ascsubtag", "hvadid", "hvpos", "hvnetw", "hvrand", "hvpone", "hvptwo", "hvqmt", "hvdev", "hvdvcmdl", "hvlocint", "hvlocphy", "hvtargid", "hydadcr"]),
        ("substack.com", ["r", "triedredirect", "publication_id", "post_id", "isFreemail"]),
        ("medium.com", ["source", "sk"]),
        ("nytimes.com", ["smid", "unlocked_article_code", "searchresultposition"]),
        ("aliexpress.com", ["spm", "algo_pvid", "algo_exp_id", "pdp_npi", "curpageLogUid", "utparam-url"]),
        ("ebay.com", ["_trkparms", "_trksid", "amdata", "hash", "epid", "var"]),
        ("bilibili.com", ["spm_id_from", "from_source", "vd_source", "share_source", "share_medium", "share_plat", "share_session_id", "share_tag", "bbid", "ts"])
    ]

    /// Known URL shortener domains for opt-in HEAD expansion.
    public static let defaultShortenerDomains: Set<String> = [
        "t.co", "bit.ly", "bitly.com", "tinyurl.com", "ow.ly", "buff.ly",
        "is.gd", "v.gd", "rb.gy", "cutt.ly", "shorturl.at", "aka.ms",
        "goo.gl", "lnkd.in", "amzn.to", "apple.co", "geni.us", "dub.sh",
        "rebrand.ly", "tiny.cc", "bl.ink", "s.id", "x.co", "fb.me",
        "trib.al", "dlvr.it", "ift.tt", "nyti.ms", "wapo.st", "bbc.in",
        "econ.st", "spr.ly", "hubs.ly", "hubs.li", "g.co", "maps.app.goo.gl"
    ]

    // MARK: - Redirect Unwrapping (100% Offline)

    private static func hostMatchesDomain(_ host: String, _ domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    private static func isGoogleHost(_ host: String) -> Bool {
        let labels = host.split(separator: ".")
        guard labels.count >= 2 else { return false }
        if labels[labels.count - 2] == "google" { return true }
        if labels.count >= 3 && labels[labels.count - 3] == "google" &&
            ["co", "com", "org", "net"].contains(labels[labels.count - 2]) {
            return true
        }
        return false
    }

    private static func isAmazonHost(_ host: String) -> Bool {
        let labels = host.split(separator: ".")
        guard labels.count >= 2 else { return false }
        if labels[labels.count - 2] == "amazon" { return true }
        if labels.count >= 3 && labels[labels.count - 3] == "amazon" &&
            ["co", "com"].contains(labels[labels.count - 2]) {
            return true
        }
        return false
    }

    public static func unwrapRedirects(_ url: URL) -> URL {
        var current = url
        for _ in 0..<5 {
            guard let next = unwrapSingleRedirect(current), next != current else {
                break
            }
            current = next
        }
        return current
    }

    private static func unwrapSingleRedirect(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased(),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let queryItems = components.queryItems ?? []
        let path = components.path.lowercased()

        func queryValue(_ names: [String]) -> URL? {
            for name in names {
                if let raw = queryItems.first(where: { $0.name.lowercased() == name })?.value,
                   let decoded = decodeCandidateURL(raw) {
                    return decoded
                }
            }
            return nil
        }

        // Outlook SafeLinks: *.safelinks.protection.outlook.com/?url=...
        if hostMatchesDomain(host, "safelinks.protection.outlook.com") {
            return queryValue(["url"])
        }

        // Google redirect: google.*/url?q=... or ?url=...
        if isGoogleHost(host) && path == "/url" {
            return queryValue(["q", "url"])
        }

        // Facebook / Instagram / Messenger link shim: l.facebook.com/l.php?u=..., l.instagram.com/?u=...
        if (hostMatchesDomain(host, "facebook.com") ||
            hostMatchesDomain(host, "instagram.com") ||
            hostMatchesDomain(host, "messenger.com")) &&
            (path == "/l.php" || host.hasPrefix("l.") || host.hasPrefix("lm.")) {
            return queryValue(["u"])
        }

        // YouTube redirect: youtube.com/redirect?q=...
        if hostMatchesDomain(host, "youtube.com") && path == "/redirect" {
            return queryValue(["q"])
        }

        // Slack redirect: slack-redir.net/link?url=...
        if hostMatchesDomain(host, "slack-redir.net") {
            return queryValue(["url"])
        }

        // LinkedIn redirect
        if hostMatchesDomain(host, "linkedin.com") &&
            (path.hasPrefix("/redir/") || path.hasPrefix("/safety/go")) {
            return queryValue(["url"])
        }

        // Reddit outbound redirect: out.reddit.com/?url=...
        if hostMatchesDomain(host, "out.reddit.com") {
            return queryValue(["url"])
        }

        // Threads redirect
        if hostMatchesDomain(host, "l.threads.net") {
            return queryValue(["u"])
        }

        // Proofpoint URL Defense v3: https://urldefense.com/v3/__https://example.com/...__;!!...
        if hostMatchesDomain(host, "urldefense.com") {
            let raw = url.absoluteString
            if let rangeStart = raw.range(of: "/v3/__"),
               let rangeEnd = raw.range(of: "__;", options: .backwards, range: rangeStart.upperBound..<raw.endIndex) {
                var inner = String(raw[rangeStart.upperBound..<rangeEnd.lowerBound])
                inner = unescapeProofpointV3(inner)
                return decodeCandidateURL(inner)
            }
        }

        // Proofpoint v2: urldefense.proofpoint.com/v2/url?u=...
        if hostMatchesDomain(host, "urldefense.proofpoint.com") {
            if let raw = queryItems.first(where: { $0.name == "u" })?.value {
                let unescaped = raw
                    .replacingOccurrences(of: "-", with: "%")
                    .replacingOccurrences(of: "_", with: "/")
                return decodeCandidateURL(unescaped)
            }
        }

        return nil
    }

    /// Decodes Proofpoint v3 `*`-escaped characters (`**` -> `*`, `*XX` hex escapes if valid).
    private static func unescapeProofpointV3(_ input: String) -> String {
        guard input.contains("*") else { return input }
        var out = ""
        out.reserveCapacity(input.count)
        let chars = Array(input)
        var i = 0
        while i < chars.count {
            if chars[i] == "*", i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "*" {
                    out.append("*")
                    i += 2
                    continue
                }
                if i + 2 < chars.count,
                   let byte = UInt8(String([next, chars[i + 2]]), radix: 16) {
                    out.append(Character(UnicodeScalar(byte)))
                    i += 3
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    private static func decodeCandidateURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: trimmed),
           let scheme = direct.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = direct.host, !host.isEmpty {
            return direct
        }
        // Only percent-decode once if direct parsing failed (prevents double-decoding %2F / %20 in query params).
        if let decoded = trimmed.removingPercentEncoding,
           decoded != trimmed,
           let parsed = URL(string: decoded),
           let scheme = parsed.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = parsed.host, !host.isEmpty {
            return parsed
        }
        return nil
    }

    private static let siteSpecificBySuffix: [String: Set<String>] = {
        var map: [String: Set<String>] = [:]
        for entry in siteSpecificTrackingParams where entry.hostSuffix != "google." && entry.hostSuffix != "amazon." {
            map[entry.hostSuffix, default: []].formUnion(entry.params)
        }
        return map
    }()

    private static let googleSiteParams: Set<String> = {
        siteSpecificTrackingParams.first { $0.hostSuffix == "google." }?.params ?? []
    }()

    private static let amazonSiteParams: Set<String> = {
        siteSpecificTrackingParams.first { $0.hostSuffix == "amazon." }?.params ?? []
    }()

    private static func matchingSiteParams(for host: String) -> Set<String>? {
        guard !host.isEmpty else { return nil }
        var matched: Set<String>? = nil

        @inline(__always)
        func merge(_ params: Set<String>) {
            if matched == nil {
                matched = params
            } else {
                matched?.formUnion(params)
            }
        }

        if isGoogleHost(host) {
            merge(googleSiteParams)
        } else if isAmazonHost(host) {
            merge(amazonSiteParams)
        }

        var current = host[...]
        while true {
            if let params = siteSpecificBySuffix[String(current)] {
                merge(params)
            }
            guard let dot = current.firstIndex(of: ".") else { break }
            current = current[current.index(after: dot)...]
        }
        return matched
    }

    // MARK: - Tracking Parameter Stripping

    public static func stripTrackingParameters(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let rawQuery = components.percentEncodedQuery, !rawQuery.isEmpty else {
            return url
        }

        let host = (components.host ?? "").lowercased()
        let siteParams = matchingSiteParams(for: host)

        // Filter raw `&`-separated segments directly so untouched parameters preserve
        // exact percent-encoding (`%2F`, `+`) and valueless flags (`?debug`).
        let rawItems = rawQuery.split(separator: "&", omittingEmptySubsequences: false).map(String.init)
        var kept: [String] = []
        kept.reserveCapacity(rawItems.count)

        for rawItem in rawItems {
            if rawItem.isEmpty {
                kept.append(rawItem)
                continue
            }
            let rawName: String
            if let eq = rawItem.firstIndex(of: "=") {
                rawName = String(rawItem[..<eq])
            } else {
                rawName = rawItem
            }
            let decodedName = (rawName.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? rawName).lowercased()

            var shouldStrip = globalTrackingParams.contains(decodedName) || (siteParams?.contains(decodedName) == true)
            if !shouldStrip {
                for prefix in trackingPrefixes where decodedName.hasPrefix(prefix) {
                    shouldStrip = true
                    break
                }
            }
            if !shouldStrip {
                kept.append(rawItem)
            }
        }

        if kept.count == rawItems.count {
            return url
        }
        let nonEmptyKept = kept.filter { !$0.isEmpty }
        components.percentEncodedQuery = nonEmptyKept.isEmpty ? nil : nonEmptyKept.joined(separator: "&")
        return components.url ?? url
    }

    // MARK: - Force HTTPS

    public static func upgradeToHTTPSIfAppropriate(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http",
              let host = url.host?.lowercased(), !host.isEmpty else {
            return url
        }
        if isLocalOrPrivateHost(host) {
            return url
        }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = "https"
        if components?.port == 80 {
            components?.port = nil
        }
        return components?.url ?? url
    }

    private static func isPrivateIPv4Bytes(_ b: (UInt8, UInt8, UInt8, UInt8)) -> Bool {
        switch (b.0, b.1) {
        case (0, _): return true                      // 0.0.0.0/8
        case (10, _): return true                     // 10.0.0.0/8
        case (100, 64...127): return true             // 100.64.0.0/10 (CGNAT)
        case (127, _): return true                    // 127.0.0.0/8 (loopback)
        case (169, 254): return true                  // 169.254.0.0/16 (link-local)
        case (172, 16...31): return true              // 172.16.0.0/12
        case (192, 168): return true                  // 192.168.0.0/16
        default: return false
        }
    }

    public static func isLocalOrPrivateHost(_ host: String) -> Bool {
        var h = host.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("[") && h.hasSuffix("]") {
            h = String(h.dropFirst().dropLast())
        }
        // Strip IPv6 zone identifier (e.g. fe80::1%en0)
        if let pct = h.firstIndex(of: "%") {
            h = String(h[..<pct])
        }
        guard !h.isEmpty else { return true }

        if h == "localhost" ||
            h.hasSuffix(".local") ||
            h.hasSuffix(".localhost") ||
            h.hasSuffix(".internal") ||
            h.hasSuffix(".lan") ||
            h.hasSuffix(".test") {
            return true
        }

        // Proper IPv4 parsing via inet_pton
        var v4 = in_addr()
        if inet_pton(AF_INET, h, &v4) == 1 {
            let bytes = withUnsafeBytes(of: v4.s_addr) { (ptr) -> (UInt8, UInt8, UInt8, UInt8) in
                (ptr[0], ptr[1], ptr[2], ptr[3])
            }
            return isPrivateIPv4Bytes(bytes)
        }

        // Proper IPv6 parsing via inet_pton (including IPv4-mapped ::ffff:a.b.c.d)
        var v6 = in6_addr()
        if inet_pton(AF_INET6, h, &v6) == 1 {
            return withUnsafeBytes(of: v6) { raw -> Bool in
                let b = raw.bindMemory(to: UInt8.self)
                let allZeroPrefix = (0..<10).allSatisfy { b[$0] == 0 }
                // :: (unspecified) or ::1 (loopback)
                if allZeroPrefix && b[10] == 0 && b[11] == 0 &&
                    b[12] == 0 && b[13] == 0 && b[14] == 0 && (b[15] == 0 || b[15] == 1) {
                    return true
                }
                // IPv4-mapped IPv6 ::ffff:0:0/96
                if allZeroPrefix && b[10] == 0xff && b[11] == 0xff {
                    return isPrivateIPv4Bytes((b[12], b[13], b[14], b[15]))
                }
                // ULA fc00::/7
                if (b[0] & 0xfe) == 0xfc {
                    return true
                }
                // Link-local fe80::/10
                if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 {
                    return true
                }
                return false
            }
        }

        // Single-label hostnames (e.g. intranet, router)
        if !h.contains(".") {
            return true
        }
        return false
    }

    // MARK: - Songlink Music Conversion

    public static func convertMusicURLToSonglink(_ url: URL) -> URL? {
        let clean = stripTrackingParameters(url)
        guard let host = clean.host?.lowercased() else { return nil }
        let path = clean.path.lowercased()
        let isMusicTrackOrAlbum: Bool = {
            if host == "open.spotify.com" || host == "play.spotify.com" {
                let parts = path.split(separator: "/").map(String.init)
                let offset = (parts.first?.hasPrefix("intl-") == true) ? 1 : 0
                if parts.count >= offset + 2 && (parts[offset] == "track" || parts[offset] == "album") {
                    return true
                }
            }
            if host == "music.apple.com" && (path.contains("/album/") || path.contains("/song/")) {
                return true
            }
            if (host == "tidal.com" || host == "listen.tidal.com") && (path.contains("/track/") || path.contains("/album/")) {
                return true
            }
            if (host == "deezer.com" || host.hasSuffix(".deezer.com")) && (path.contains("/track/") || path.contains("/album/")) {
                return true
            }
            return false
        }()
        guard isMusicTrackOrAlbum else { return nil }
        let allowed = CharacterSet.urlPathAllowed.union(CharacterSet(charactersIn: "%"))
        guard let encoded = clean.absoluteString.addingPercentEncoding(withAllowedCharacters: allowed) else {
            return nil
        }
        return URL(string: "https://song.link/\(encoded)")
    }

    // MARK: - Mailto Cleanup

    public static func stripMailtoPrefix(_ text: String) -> String {
        guard text.lowercased().hasPrefix("mailto:") else {
            return text
        }
        var remainder = String(text.dropFirst(7))
        if let qIdx = remainder.firstIndex(of: "?") {
            remainder = String(remainder[..<qIdx])
        }
        if let hashIdx = remainder.firstIndex(of: "#") {
            remainder = String(remainder[..<hashIdx])
        }
        return remainder.removingPercentEncoding ?? remainder
    }

    // MARK: - Opt-in Short URL Expansion (Network HEAD, redirect-blocking)

    private final class RedirectBlockerDelegate: NSObject, URLSessionTaskDelegate, Sendable {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            // Capture redirects manually via Location header; never follow automatically or hit final targets.
            completionHandler(nil)
        }
    }

    private static let redirectBlockerDelegate = RedirectBlockerDelegate()
    private static let redirectBlockingSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: redirectBlockerDelegate, delegateQueue: nil)
    }()

    public static func isShortenerURL(_ url: URL, customDomains: [String]) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        if defaultShortenerDomains.contains(bare) { return true }
        for d in customDomains {
            let cleaned = d.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !cleaned.isEmpty && (bare == cleaned || bare.hasSuffix("." + cleaned)) {
                return true
            }
        }
        return false
    }

    public static func expandShortURLIfNeeded(
        _ url: URL,
        customDomains: [String],
        timeoutSeconds: TimeInterval = 1.5,
        maxHops: Int = 5
    ) async -> URL {
        guard let initialScheme = url.scheme?.lowercased(),
              initialScheme == "http" || initialScheme == "https",
              let initialHost = url.host,
              !isLocalOrPrivateHost(initialHost),
              isShortenerURL(url, customDomains: customDomains) else {
            return url
        }

        var current = url
        var visited: Set<String> = [current.absoluteString]

        for _ in 0..<maxHops {
            guard isShortenerURL(current, customDomains: customDomains),
                  let currentHost = current.host,
                  !isLocalOrPrivateHost(currentHost) else {
                break
            }

            var request = URLRequest(url: current)
            request.httpMethod = "HEAD"
            request.timeoutInterval = timeoutSeconds

            do {
                let (_, response) = try await redirectBlockingSession.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (300...399).contains(http.statusCode),
                      let location = http.value(forHTTPHeaderField: "Location"),
                      let nextURL = URL(string: location, relativeTo: current)?.absoluteURL,
                      let nextScheme = nextURL.scheme?.lowercased(),
                      (nextScheme == "http" || nextScheme == "https"),
                      let nextHost = nextURL.host,
                      !nextHost.isEmpty,
                      !isLocalOrPrivateHost(nextHost),
                      !visited.contains(nextURL.absoluteString) else {
                    break
                }
                visited.insert(nextURL.absoluteString)
                current = nextURL
            } catch {
                // Best-effort: never fail or drop the link if offline/timed out
                break
            }
        }

        return current
    }
}
