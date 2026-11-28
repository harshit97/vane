import Foundation

public struct URLCleaner: Sendable {

    // MARK: - 200+ Tracking Query Parameters (Exact + Prefix)

    private static let globalTrackingParamList = """
    utm_source utm_medium utm_campaign utm_term utm_content utm_id utm_source_platform
    utm_creative_format utm_marketing_tactic utm_cid utm_reader utm_referrer utm_name
    utm_social utm_social-type utm_brand utm_pubreferrer utm_swu utm_viz_id utm_expid
    gclid gclsrc gbraid wbraid dclid _ga _gl _gac gad_source gad_campaignid srsltid
    ved ei gs_lcrp gs_l oq aqs sxsrf sca_esv sourceid uact iflsig bih biw
    fbclid fb_action_ids fb_action_types fb_ref fb_source fb_comment_id
    action_object_map action_type_map action_ref_map mibextid sfnsn igsh igshid
    ig_rid ig_mid ig_cache_key msclkid cvid ocid li_fat_id lipi licu trk trkinfo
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
    sfmc_sub j l u jb mid et_rid et_cid spjobid spmailingid spreportid spuserid
    stm_source stm_medium stm_campaign stm_term stm_content cm_mmc cm_mmca1
    cm_mmca2 cm_mmca3 cm_lm cm_sp cm_re wt.mc_id wt.mc_ev wt.srch wt.tsrc wt.z_ric
    intcmp int_cmp intcid int_source int_medium int_campaign ad_id adset_id
    campaign_id ad_name adset_name campaign_name clickid click_id aff_id
    affiliate_id aff_sub subid partner_id ref_src ref_url referrer source_caller
    __s __hssc __hstc __hsfp hsformtracking guccounter guce_referrer
    guce_referrer_sig nb nb_sb_ss crid sprefix dib dib_tag pf_rd_r pf_rd_p pf_rd_m
    pf_rd_s pf_rd_t pf_rd_i pd_rd_r pd_rd_w pd_rd_wg pd_rd_i qid psc smid th
    content-id ref_ nd pt sp_csd sp_atk sp_la ml_subscriber ml_subscriber_hash
    ck_subscriber_id bsft_clkid bsft_uid bsft_eid bsft_aaid bsft_ek bsft_lx
    bsft_tv bsft_mime_type ito itc itid ns_mchannel ns_source ns_campaign
    ns_linkname ns_fee zanpid awc cjevent cjdata nr_email_referer trk_contact
    trk_msg trk_module trk_sid gdfms gdftrk gdffi _ke k_clickid ef_id s_kwcid
    al_applink_data app_clickref partner promo share_source share_medium
    share_token __tn__ eid epa cft hc_ref fref ref_type rcid scid t_id vgo_ee
    wprov wt_mc xtor xtref y_b_m ysclid
    """

    public static let globalTrackingParams: Set<String> = Set(
        globalTrackingParamList.split(whereSeparator: \.isWhitespace).map(String.init)
    )

    public static let trackingPrefixes: [String] = [
        "utm_", "mtm_", "pk_", "hsa_", "oly_", "bsft_", "pd_rd_", "pf_rd_", "at_", "mc_"
    ]

    /// Site-specific tracking parameters stripped only on matching host suffixes.
    public static let siteSpecificTrackingParams: [(hostSuffix: String, params: Set<String>)] = [
        ("youtube.com", ["si", "pp", "feature", "ab_channel", "kw"]),
        ("youtu.be", ["si", "feature"]),
        ("x.com", ["s", "t", "cxt", "cn", "ref_src", "ref_url"]),
        ("twitter.com", ["s", "t", "cxt", "cn", "ref_src", "ref_url"]),
        ("spotify.com", ["si", "nd", "context", "pt", "dl_branch"]),
        ("tiktok.com", ["_r", "_t", "is_from_webapp", "sender_device", "sender_web_id", "u_code", "checksum", "sec_uid", "sec_user_id", "share_app_id", "share_item_id"]),
        ("reddit.com", ["share_id", "rdt", "context", "ref", "ref_source", "st", "sh"]),
        ("amazon.", ["ref", "tag", "qid", "sr", "keywords", "psc", "linkcode", "linkid", "camp", "creative", "creativeasin", "ascsubtag", "hvadid", "hvpos", "hvnetw", "hvrand", "hvpone", "hvptwo", "hvqmt", "hvdev", "hvdvcmdl", "hvlocint", "hvlocphy", "hvtargid", "hydadcr"]),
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
        if host.hasSuffix(".safelinks.protection.outlook.com") || host == "safelinks.protection.outlook.com" {
            return queryValue(["url"])
        }

        // Google redirect: google.*/url?q=... or ?url=...
        if (host == "google.com" || host.hasSuffix(".google.com") || host.contains(".google.")) && path == "/url" {
            return queryValue(["q", "url"])
        }

        // Facebook / Instagram / Messenger link shim: l.facebook.com/l.php?u=..., l.instagram.com/?u=...
        if (host.hasSuffix("facebook.com") || host.hasSuffix("instagram.com") || host.hasSuffix("messenger.com")) &&
            (path == "/l.php" || host.hasPrefix("l.") || host.hasPrefix("lm.")) {
            return queryValue(["u"])
        }

        // YouTube redirect: youtube.com/redirect?q=...
        if (host == "youtube.com" || host.hasSuffix(".youtube.com")) && path == "/redirect" {
            return queryValue(["q"])
        }

        // Slack redirect: slack-redir.net/link?url=...
        if host == "slack-redir.net" || host.hasSuffix(".slack-redir.net") {
            return queryValue(["url"])
        }

        // LinkedIn redirect
        if (host == "linkedin.com" || host.hasSuffix(".linkedin.com")) &&
            (path.hasPrefix("/redir/") || path.hasPrefix("/safety/go")) {
            return queryValue(["url"])
        }

        // Reddit outbound redirect: out.reddit.com/?url=...
        if host == "out.reddit.com" {
            return queryValue(["url"])
        }

        // DuckDuckGo / Yandex / Apple Mail proxy / generic /redirect?url=
        if host == "l.threads.net" {
            return queryValue(["u"])
        }

        // Proofpoint URL Defense v3: https://urldefense.com/v3/__https://example.com/...__;!!...
        if host == "urldefense.com" || host.hasSuffix(".urldefense.com") {
            if let rangeStart = url.absoluteString.range(of: "/v3/__"),
               let rangeEnd = url.absoluteString.range(of: "__;", range: rangeStart.upperBound..<url.absoluteString.endIndex) {
                let inner = String(url.absoluteString[rangeStart.upperBound..<rangeEnd.lowerBound])
                return decodeCandidateURL(inner)
            }
        }

        // Proofpoint v2: urldefense.proofpoint.com/v2/url?u=...
        if host == "urldefense.proofpoint.com" {
            if let raw = queryItems.first(where: { $0.name == "u" })?.value {
                let unescaped = raw
                    .replacingOccurrences(of: "-", with: "%")
                    .replacingOccurrences(of: "_", with: "/")
                return decodeCandidateURL(unescaped)
            }
        }

        return nil
    }

    private static func decodeCandidateURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let direct = URL(string: trimmed),
           let scheme = direct.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           direct.host != nil {
            return direct
        }
        if let decoded = trimmed.removingPercentEncoding,
           let parsed = URL(string: decoded),
           let scheme = parsed.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           parsed.host != nil {
            return parsed
        }
        return nil
    }

    // MARK: - Tracking Parameter Stripping

    public static func stripTrackingParameters(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems, !items.isEmpty else {
            return url
        }

        let host = (components.host ?? "").lowercased()
        var siteParams = Set<String>()
        for entry in siteSpecificTrackingParams {
            if host == entry.hostSuffix || host.hasSuffix("." + entry.hostSuffix) ||
                (entry.hostSuffix.hasSuffix(".") && host.contains(entry.hostSuffix)) {
                siteParams.formUnion(entry.params)
            }
        }

        let filtered = items.filter { item in
            let lower = item.name.lowercased()
            if globalTrackingParams.contains(lower) { return false }
            if siteParams.contains(lower) { return false }
            for prefix in trackingPrefixes where lower.hasPrefix(prefix) {
                return false
            }
            return true
        }

        if filtered.count == items.count {
            return url
        }
        components.queryItems = filtered.isEmpty ? nil : filtered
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

    public static func isLocalOrPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased()
        if h == "localhost" || h == "127.0.0.1" || h == "::1" || h == "[::1]" || h == "0.0.0.0" {
            return true
        }
        if h.hasSuffix(".local") || h.hasSuffix(".localhost") || h.hasSuffix(".internal") || h.hasSuffix(".lan") || h.hasSuffix(".test") {
            return true
        }
        if !h.contains(".") {
            return true
        }
        if h.hasPrefix("127.") || h.hasPrefix("10.") || h.hasPrefix("192.168.") || h.hasPrefix("169.254.") {
            return true
        }
        // 172.16.0.0 - 172.31.255.255
        if h.hasPrefix("172.") {
            let parts = h.split(separator: ".")
            if parts.count == 4, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }

    // MARK: - Songlink Music Conversion

    public static func convertMusicURLToSonglink(_ url: URL) -> URL? {
        guard let host = url.host?.lowercased() else { return nil }
        let path = url.path.lowercased()
        let isMusicTrackOrAlbum: Bool = {
            if host == "open.spotify.com" && (path.hasPrefix("/track/") || path.hasPrefix("/album/")) {
                return true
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
        guard let encoded = url.absoluteString.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://song.link/\(encoded)")
    }

    // MARK: - Mailto Cleanup

    public static func stripMailtoPrefix(_ text: String) -> String {
        if text.lowercased().hasPrefix("mailto:") {
            return String(text.dropFirst(7))
        }
        return text
    }

    // MARK: - Opt-in Short URL Expansion (Network HEAD)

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
        timeoutSeconds: TimeInterval = 1.5
    ) async -> URL {
        guard isShortenerURL(url, customDomains: customDomains) else {
            return url
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeoutSeconds
        config.timeoutIntervalForResource = timeoutSeconds
        config.httpCookieAcceptPolicy = .never
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        do {
            let (_, response) = try await session.data(for: request)
            if let finalURL = response.url,
               let scheme = finalURL.scheme?.lowercased(),
               scheme == "http" || scheme == "https" {
                return finalURL
            }
        } catch {
            // Best-effort: never fail or drop the link if offline/timed out
        }
        return url
    }
}
