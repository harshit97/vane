import Foundation

extension URL {
    /// Lowercased host without a leading `www.`, or nil when the URL has no host.
    public var hostWithoutWWW: String? {
        guard let host = host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
