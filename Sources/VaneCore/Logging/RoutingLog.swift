import Foundation

public struct RoutingLogEntry: Sendable {
    public let timestamp = Date()
    public let decision: RouteDecision
    public let sourceAppBundleID: String?
    public let destination: Destination
    public let destinationDisplayName: String

    public init(
        decision: RouteDecision,
        sourceAppBundleID: String?,
        destination: Destination,
        destinationDisplayName: String
    ) {
        self.decision = decision
        self.sourceAppBundleID = sourceAppBundleID
        self.destination = destination
        self.destinationDisplayName = destinationDisplayName
    }
}

/// The most recent routed links, newest first. In memory only.
@MainActor
public final class RoutingLog {
    private static let maxEntries = 200

    public private(set) var entries: [RoutingLogEntry] = [] {
        didSet { onUpdate?() }
    }
    public var onUpdate: (() -> Void)?

    public init() {}

    public func record(_ entry: RoutingLogEntry) {
        entries = Array(([entry] + entries).prefix(Self.maxEntries))
    }

    public func clear() {
        entries = []
    }
}
