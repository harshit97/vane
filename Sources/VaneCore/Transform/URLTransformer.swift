import Foundation
import JavaScriptCore

public struct TransformOutcome: Sendable {
    public let url: URL
    public let changed: Bool
    public let errorMessage: String?

    public init(url: URL, changed: Bool, errorMessage: String? = nil) {
        self.url = url
        self.changed = changed
        self.errorMessage = errorMessage
    }
}

/// Lazy-loaded JavaScriptCore URL transformer.
/// Allocates zero JSContext memory until a user explicitly enables a JS transform script.
public final class URLTransformer: @unchecked Sendable {
    private let lock = NSLock()
    private var context: JSContext?

    public init() {}

    /// Releases the JSContext when JS transforms are disabled, reclaiming memory immediately.
    public func releaseIfUnused() {
        lock.lock()
        context = nil
        lock.unlock()
    }

    public func transform(url: URL, script: String, sourceAppBundleID: String? = nil) -> TransformOutcome {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TransformOutcome(url: url, changed: false)
        }

        lock.lock()
        defer { lock.unlock() }

        let ctx: JSContext
        if let existing = context {
            ctx = existing
        } else {
            guard let created = JSContext() else {
                return TransformOutcome(url: url, changed: false, errorMessage: "Failed to initialize JSContext")
            }
            created.evaluateScript(Self.urlPolyfillJS)
            context = created
            ctx = created
        }

        var capturedError: String?
        ctx.exceptionHandler = { _, exception in
            capturedError = exception?.toString() ?? "Unknown JavaScript error"
        }

        let escapedURL = Self.jsStringLiteral(url.absoluteString)
        let escapedSource = sourceAppBundleID.map(Self.jsStringLiteral) ?? "null"

        let wrapped = """
        (function() {
            const $ = {
                url: new URL(\(escapedURL)),
                sourceApp: \(escapedSource)
            };
            \(trimmed)
            return $.url ? (typeof $.url === 'string' ? $.url : $.url.href) : null;
        })();
        """

        let result = ctx.evaluateScript(wrapped)
        if let err = capturedError {
            return TransformOutcome(url: url, changed: false, errorMessage: err)
        }
        guard let resultStr = result?.toString(),
              result?.isNull == false,
              result?.isUndefined == false,
              let newURL = URL(string: resultStr),
              newURL.scheme != nil else {
            return TransformOutcome(url: url, changed: false, errorMessage: "Transform script did not produce a valid URL")
        }
        return TransformOutcome(url: newURL, changed: newURL.absoluteString != url.absoluteString)
    }

    private static func jsStringLiteral(_ str: String) -> String {
        var out = "\""
        for ch in str {
            switch ch {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(ch)
            }
        }
        out += "\""
        return out
    }

    /// Minimal WHATWG-compatible URL & URLSearchParams polyfill for JavaScriptCore.
    private static let urlPolyfillJS = """
    class URLSearchParams {
        constructor(init = '') {
            this._pairs = [];
            if (typeof init === 'string') {
                const s = init.startsWith('?') ? init.slice(1) : init;
                if (s.length > 0) {
                    for (const part of s.split('&')) {
                        if (!part) continue;
                        const idx = part.indexOf('=');
                        if (idx === -1) {
                            this._pairs.push([decodeURIComponent(part.replace(/\\+/g, ' ')), '']);
                        } else {
                            this._pairs.push([
                                decodeURIComponent(part.slice(0, idx).replace(/\\+/g, ' ')),
                                decodeURIComponent(part.slice(idx + 1).replace(/\\+/g, ' '))
                            ]);
                        }
                    }
                }
            }
        }
        get(name) { const p = this._pairs.find(([k]) => k === name); return p ? p[1] : null; }
        getAll(name) { return this._pairs.filter(([k]) => k === name).map(([, v]) => v); }
        has(name) { return this._pairs.some(([k]) => k === name); }
        set(name, value) {
            let replaced = false;
            const out = [];
            for (const pair of this._pairs) {
                if (pair[0] === name) {
                    if (!replaced) { out.push([name, String(value)]); replaced = true; }
                } else {
                    out.push(pair);
                }
            }
            if (!replaced) out.push([name, String(value)]);
            this._pairs = out;
        }
        append(name, value) { this._pairs.push([name, String(value)]); }
        delete(name) { this._pairs = this._pairs.filter(([k]) => k !== name); }
        keys() { return this._pairs.map(([k]) => k); }
        entries() { return this._pairs.slice(); }
        forEach(fn) { for (const [k, v] of this._pairs) fn(v, k, this); }
        toString() {
            return this._pairs.map(([k, v]) => encodeURIComponent(k) + '=' + encodeURIComponent(v)).join('&');
        }
    }

    class URL {
        constructor(input) {
            const m = String(input).match(/^([a-zA-Z][a-zA-Z0-9+.-]*):(?:\\/\\/([^\\/?#]*))?([^?#]*)(?:\\?([^#]*))?(?:#(.*))?$/);
            if (!m) throw new TypeError('Invalid URL: ' + input);
            this.protocol = m[1].toLowerCase() + ':';
            const authority = m[2] || '';
            this._hasAuthority = String(input).includes('://');
            const atIdx = authority.lastIndexOf('@');
            const hostPort = atIdx >= 0 ? authority.slice(atIdx + 1) : authority;
            const colonIdx = hostPort.lastIndexOf(':');
            if (colonIdx >= 0 && !hostPort.endsWith(']')) {
                this.hostname = hostPort.slice(0, colonIdx);
                this.port = hostPort.slice(colonIdx + 1);
            } else {
                this.hostname = hostPort;
                this.port = '';
            }
            this.pathname = m[3] || (this._hasAuthority ? '/' : '');
            this._searchParams = new URLSearchParams(m[4] || '');
            this.hash = m[5] !== undefined ? '#' + m[5] : '';
        }
        get host() { return this.port ? this.hostname + ':' + this.port : this.hostname; }
        set host(v) {
            const idx = String(v).lastIndexOf(':');
            if (idx >= 0) { this.hostname = v.slice(0, idx); this.port = v.slice(idx + 1); }
            else { this.hostname = v; this.port = ''; }
        }
        get origin() { return this._hasAuthority ? this.protocol + '//' + this.host : 'null'; }
        get searchParams() { return this._searchParams; }
        get search() {
            const s = this._searchParams.toString();
            return s ? '?' + s : '';
        }
        set search(v) { this._searchParams = new URLSearchParams(String(v || '')); }
        get href() {
            const auth = this._hasAuthority ? '//' + this.host : '';
            return this.protocol + auth + this.pathname + this.search + this.hash;
        }
        set href(v) {
            const next = new URL(v);
            this.protocol = next.protocol;
            this._hasAuthority = next._hasAuthority;
            this.hostname = next.hostname;
            this.port = next.port;
            this.pathname = next.pathname;
            this._searchParams = next._searchParams;
            this.hash = next.hash;
        }
        toString() { return this.href; }
    }
    """
}
