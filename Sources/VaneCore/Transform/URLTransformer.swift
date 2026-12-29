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

/// Lazy-loaded JavaScriptCore URL transformer with per-execution context isolation,
/// argument passing (no source interpolation), execution timeout watchdog, and idle VM release.
public final class URLTransformer: @unchecked Sendable {
    private let lock = NSLock()
    private let workerQueue = DispatchQueue(label: "dev.harshit.vane.js-transform", qos: .userInitiated)
    private let ttlQueue = DispatchQueue(label: "dev.harshit.vane.js-ttl", qos: .utility)

    private var virtualMachine: JSVirtualMachine?
    private var idleReleaseWorkItem: DispatchWorkItem?
    private var inFlightCount: Int = 0
    private var isWorkerWedged: Bool = false

    public let timeoutSeconds: TimeInterval
    public let idleTTLSeconds: TimeInterval

    public init(timeoutSeconds: TimeInterval = 0.5, idleTTLSeconds: TimeInterval = 60.0) {
        self.timeoutSeconds = timeoutSeconds
        self.idleTTLSeconds = idleTTLSeconds
    }

    /// Releases the JSVirtualMachine immediately, reclaiming JSC heap memory.
    public func releaseIfUnused() {
        lock.lock()
        idleReleaseWorkItem?.cancel()
        idleReleaseWorkItem = nil
        if inFlightCount == 0 {
            virtualMachine = nil
        }
        lock.unlock()
    }

    private func scheduleIdleReleaseLocked() {
        idleReleaseWorkItem?.cancel()
        guard idleTTLSeconds > 0 else {
            idleReleaseWorkItem = nil
            return
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            if self.inFlightCount == 0 {
                self.virtualMachine = nil
            }
            self.idleReleaseWorkItem = nil
            self.lock.unlock()
        }
        idleReleaseWorkItem = item
        ttlQueue.asyncAfter(deadline: .now() + idleTTLSeconds, execute: item)
    }

    public func transform(url: URL, script: String, sourceAppBundleID: String? = nil) -> TransformOutcome {
        let trimmed = script.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return TransformOutcome(url: url, changed: false)
        }

        let inputURLString = url.absoluteString
        let sourceApp = sourceAppBundleID

        lock.lock()
        if isWorkerWedged {
            lock.unlock()
            return TransformOutcome(
                url: url,
                changed: false,
                errorMessage: "Transform timed out — restart Vane if a script entered an infinite loop"
            )
        }
        inFlightCount += 1
        idleReleaseWorkItem?.cancel()
        idleReleaseWorkItem = nil
        lock.unlock()

        final class CallState: @unchecked Sendable {
            let lock = NSLock()
            var completedOutcome: TransformOutcome?
            var timedOut: Bool = false
        }

        let state = CallState()
        let semaphore = DispatchSemaphore(value: 0)

        workerQueue.async { [weak self] in
            guard let self else {
                semaphore.signal()
                return
            }

            // Skip execution if the caller already timed out waiting in the queue
            state.lock.lock()
            let alreadyTimedOut = state.timedOut
            state.lock.unlock()

            let outcome: TransformOutcome
            if alreadyTimedOut {
                outcome = TransformOutcome(url: url, changed: false, errorMessage: "Transform cancelled after timeout")
            } else {
                let vm: JSVirtualMachine?
                self.lock.lock()
                if let existing = self.virtualMachine {
                    vm = existing
                } else {
                    let created = JSVirtualMachine()
                    self.virtualMachine = created
                    vm = created
                }
                self.lock.unlock()

                if let vm {
                    outcome = Self.evaluateIsolated(
                        virtualMachine: vm,
                        originalURL: url,
                        inputURLString: inputURLString,
                        script: trimmed,
                        sourceAppBundleID: sourceApp
                    )
                } else {
                    outcome = TransformOutcome(url: url, changed: false, errorMessage: "Failed to initialize JSVirtualMachine")
                }
            }

            let wasTimedOut: Bool
            state.lock.lock()
            state.completedOutcome = outcome
            wasTimedOut = state.timedOut
            state.lock.unlock()

            self.lock.lock()
            self.inFlightCount = max(0, self.inFlightCount - 1)
            // Self-heal if a slow (non-infinite) script eventually completed
            self.isWorkerWedged = false
            if wasTimedOut && self.inFlightCount == 0 {
                self.virtualMachine = nil
            } else if self.inFlightCount == 0 {
                self.scheduleIdleReleaseLocked()
            }
            self.lock.unlock()
            semaphore.signal()
        }

        let waitResult = semaphore.wait(timeout: .now() + timeoutSeconds)
        if waitResult == .timedOut {
            state.lock.lock()
            state.timedOut = true
            let lateOutcome = state.completedOutcome
            state.lock.unlock()

            if let lateOutcome {
                return lateOutcome
            }

            lock.lock()
            isWorkerWedged = true
            idleReleaseWorkItem?.cancel()
            idleReleaseWorkItem = nil
            lock.unlock()

            return TransformOutcome(
                url: url,
                changed: false,
                errorMessage: "Transform script timed out after \(String(format: "%.2f", timeoutSeconds))s — restart Vane if a script entered an infinite loop"
            )
        }

        state.lock.lock()
        let outcome = state.completedOutcome ?? TransformOutcome(url: url, changed: false, errorMessage: "Transform execution failed")
        state.lock.unlock()
        return outcome
    }

    private static func evaluateIsolated(
        virtualMachine: JSVirtualMachine,
        originalURL: URL,
        inputURLString: String,
        script: String,
        sourceAppBundleID: String?
    ) -> TransformOutcome {
        // Fresh JSContext per call guarantees complete global & Object.prototype isolation.
        guard let ctx = JSContext(virtualMachine: virtualMachine) else {
            return TransformOutcome(url: originalURL, changed: false, errorMessage: "Failed to initialize JSContext")
        }

        var polyfillError: String?
        ctx.exceptionHandler = { _, exception in
            polyfillError = exception?.toString() ?? "Polyfill evaluation failed"
        }

        ctx.evaluateScript(urlPolyfillJS)
        if let err = polyfillError {
            return TransformOutcome(url: originalURL, changed: false, errorMessage: "URL polyfill failed: \(err)")
        }
        guard ctx.objectForKeyedSubscript("URL")?.isUndefined == false,
              ctx.objectForKeyedSubscript("URLSearchParams")?.isUndefined == false else {
            return TransformOutcome(url: originalURL, changed: false, errorMessage: "URL polyfill did not initialize required globals")
        }

        var capturedError: String?
        ctx.exceptionHandler = { _, exception in
            capturedError = exception?.toString() ?? "Unknown JavaScript error"
        }

        // Compile only the user script; pass URL and sourceApp as runtime arguments (zero interpolation).
        let fnSource = """
        (function(inputURL, sourceApp) {
            "use strict";
            const $ = {
                url: new URL(inputURL),
                sourceApp: sourceApp
            };
            \(script)
            return $.url ? (typeof $.url === 'string' ? $.url : $.url.href) : null;
        })
        """

        guard let fn = ctx.evaluateScript(fnSource),
              capturedError == nil,
              !fn.isUndefined,
              !fn.isNull else {
            return TransformOutcome(
                url: originalURL,
                changed: false,
                errorMessage: capturedError ?? "Failed to compile transform script"
            )
        }

        let sourceArg: Any = sourceAppBundleID ?? NSNull()
        let result = fn.call(withArguments: [inputURLString, sourceArg])
        if let err = capturedError {
            return TransformOutcome(url: originalURL, changed: false, errorMessage: err)
        }
        guard let resultStr = result?.toString(),
              result?.isNull == false,
              result?.isUndefined == false,
              let newURL = URL(string: resultStr),
              newURL.scheme != nil else {
            return TransformOutcome(url: originalURL, changed: false, errorMessage: "Transform script did not produce a valid URL")
        }
        return TransformOutcome(url: newURL, changed: newURL.absoluteString != originalURL.absoluteString)
    }

    /// Minimal WHATWG-compatible URL & URLSearchParams polyfill for JavaScriptCore.
    private static let urlPolyfillJS = #"""
    (function() {
        function _safeDecode(s) {
            const replaced = String(s).replace(/\+/g, ' ');
            try {
                return decodeURIComponent(replaced);
            } catch (_) {
                return replaced;
            }
        }

        function _encodeParam(s) {
            return encodeURIComponent(String(s));
        }

        function _parseHostPort(raw) {
            const s = String(raw);
            if (s.startsWith('[')) {
                const closeIdx = s.indexOf(']');
                if (closeIdx >= 0) {
                    const hostname = s.slice(0, closeIdx + 1);
                    const rest = s.slice(closeIdx + 1);
                    if (rest.startsWith(':')) {
                        return { hostname, port: rest.slice(1) };
                    }
                    return { hostname, port: '' };
                }
            }
            const colonIdx = s.lastIndexOf(':');
            if (colonIdx >= 0) {
                return { hostname: s.slice(0, colonIdx), port: s.slice(colonIdx + 1) };
            }
            return { hostname: s, port: '' };
        }

        function _makeIterator(items) {
            let idx = 0;
            return {
                next() {
                    if (idx < items.length) {
                        return { value: items[idx++], done: false };
                    }
                    return { value: undefined, done: true };
                },
                [Symbol.iterator]() {
                    return this;
                }
            };
        }

        class URLSearchParams {
            constructor(init = '') {
                this._pairs = [];
                if (init instanceof URLSearchParams) {
                    this._pairs = init._pairs.map(([k, v, hasEq]) => [k, v, hasEq]);
                } else if (Array.isArray(init)) {
                    for (const entry of init) {
                        if (entry && entry.length >= 2) {
                            this._pairs.push([String(entry[0]), String(entry[1]), true]);
                        }
                    }
                } else if (init && typeof init === 'object') {
                    for (const k of Object.keys(init)) {
                        this._pairs.push([String(k), String(init[k]), true]);
                    }
                } else if (typeof init === 'string') {
                    const s = init.startsWith('?') ? init.slice(1) : init;
                    if (s.length > 0) {
                        for (const part of s.split('&')) {
                            if (!part) continue;
                            const idx = part.indexOf('=');
                            if (idx === -1) {
                                this._pairs.push([_safeDecode(part), '', false]);
                            } else {
                                this._pairs.push([
                                    _safeDecode(part.slice(0, idx)),
                                    _safeDecode(part.slice(idx + 1)),
                                    true
                                ]);
                            }
                        }
                    }
                }
            }
            get size() { return this._pairs.length; }
            get(name) {
                const key = String(name);
                const p = this._pairs.find(([k]) => k === key);
                return p ? p[1] : null;
            }
            getAll(name) {
                const key = String(name);
                return this._pairs.filter(([k]) => k === key).map(([, v]) => v);
            }
            has(name) {
                const key = String(name);
                return this._pairs.some(([k]) => k === key);
            }
            set(name, value) {
                const key = String(name);
                const val = String(value);
                let replaced = false;
                const out = [];
                for (const pair of this._pairs) {
                    if (pair[0] === key) {
                        if (!replaced) { out.push([key, val, true]); replaced = true; }
                    } else {
                        out.push(pair);
                    }
                }
                if (!replaced) out.push([key, val, true]);
                this._pairs = out;
            }
            append(name, value) { this._pairs.push([String(name), String(value), true]); }
            delete(name) {
                const key = String(name);
                this._pairs = this._pairs.filter(([k]) => k !== key);
            }
            sort() {
                this._pairs.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
            }
            keys() { return _makeIterator(this._pairs.map(([k]) => k)); }
            values() { return _makeIterator(this._pairs.map(([, v]) => v)); }
            entries() { return _makeIterator(this._pairs.map(([k, v]) => [k, v])); }
            [Symbol.iterator]() { return this.entries(); }
            forEach(fn, thisArg) {
                for (const [k, v] of this._pairs) {
                    fn.call(thisArg, v, k, this);
                }
            }
            toString() {
                return this._pairs.map(([k, v, hasEq]) => {
                    if (!hasEq && v === '') return _encodeParam(k);
                    return _encodeParam(k) + '=' + _encodeParam(v);
                }).join('&');
            }
        }

        class URL {
            constructor(input) {
                const m = String(input).match(/^([a-zA-Z][a-zA-Z0-9+.-]*):(?:\/\/([^\/?#]*))?([^?#]*)(?:\?([^#]*))?(?:#(.*))?$/);
                if (!m) throw new TypeError('Invalid URL: ' + input);
                this._protocol = m[1].toLowerCase() + ':';
                this._hasAuthority = m[2] !== undefined;
                const authority = m[2] || '';
                const atIdx = authority.lastIndexOf('@');
                let hostPort = authority;
                if (atIdx >= 0) {
                    const userinfo = authority.slice(0, atIdx);
                    hostPort = authority.slice(atIdx + 1);
                    const uColon = userinfo.indexOf(':');
                    if (uColon >= 0) {
                        this.username = userinfo.slice(0, uColon);
                        this.password = userinfo.slice(uColon + 1);
                    } else {
                        this.username = userinfo;
                        this.password = '';
                    }
                } else {
                    this.username = '';
                    this.password = '';
                }
                const parsed = _parseHostPort(hostPort);
                this.hostname = parsed.hostname;
                this.port = parsed.port;
                this._pathname = m[3] || (this._hasAuthority ? '/' : '');
                this._searchParams = new URLSearchParams(m[4] !== undefined ? m[4] : '');
                this._hash = m[5] !== undefined && m[5].length > 0 ? '#' + m[5] : '';
            }
            get protocol() { return this._protocol; }
            set protocol(v) {
                const raw = String(v).trim().replace(/:$/, '');
                if (/^[a-zA-Z][a-zA-Z0-9+.-]*$/.test(raw)) {
                    this._protocol = raw.toLowerCase() + ':';
                }
            }
            get pathname() { return this._pathname; }
            set pathname(v) {
                const s = String(v ?? '');
                if (this._hasAuthority) {
                    this._pathname = s.length === 0 ? '/' : (s.startsWith('/') ? s : '/' + s);
                } else {
                    this._pathname = s;
                }
            }
            get hash() { return this._hash; }
            set hash(v) {
                const s = String(v ?? '');
                if (s === '' || s === '#') {
                    this._hash = '';
                } else {
                    this._hash = s.startsWith('#') ? s : '#' + s;
                }
            }
            get host() { return this.port ? this.hostname + ':' + this.port : this.hostname; }
            set host(v) {
                const parsed = _parseHostPort(v);
                this.hostname = parsed.hostname;
                this.port = parsed.port;
            }
            get origin() { return this._hasAuthority ? this.protocol + '//' + this.host : 'null'; }
            get searchParams() { return this._searchParams; }
            get search() {
                const s = this._searchParams.toString();
                return s ? '?' + s : '';
            }
            set search(v) { this._searchParams = new URLSearchParams(String(v || '')); }
            get href() {
                let userPart = '';
                if (this.username || this.password) {
                    userPart = this.username + (this.password ? ':' + this.password : '') + '@';
                }
                const auth = this._hasAuthority ? '//' + userPart + this.host : '';
                return this.protocol + auth + this.pathname + this.search + this.hash;
            }
            set href(v) {
                const next = new URL(v);
                this._protocol = next._protocol;
                this._hasAuthority = next._hasAuthority;
                this.username = next.username;
                this.password = next.password;
                this.hostname = next.hostname;
                this.port = next.port;
                this._pathname = next._pathname;
                this._searchParams = next._searchParams;
                this._hash = next._hash;
            }
            toString() { return this.href; }
        }

        Object.defineProperty(globalThis, 'URL', { value: URL, writable: false, configurable: false });
        Object.defineProperty(globalThis, 'URLSearchParams', { value: URLSearchParams, writable: false, configurable: false });
    })();
    """#
}
