import Foundation

public struct RoutingLogEntry: Codable, Identifiable, Sendable {
    public let id: UUID
    public let timestamp: Date
    public let originalURL: String
    public let finalURL: String
    public let sourceAppBundleID: String?
    public let destinationKey: String
    public let destinationDisplayName: String
    public let matchedRuleName: String?
    public let trace: [String]
    public let elapsedMicroseconds: UInt64

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        originalURL: String,
        finalURL: String,
        sourceAppBundleID: String?,
        destinationKey: String,
        destinationDisplayName: String,
        matchedRuleName: String?,
        trace: [String],
        elapsedMicroseconds: UInt64
    ) {
        self.id = id
        self.timestamp = timestamp
        self.originalURL = originalURL
        self.finalURL = finalURL
        self.sourceAppBundleID = sourceAppBundleID
        self.destinationKey = destinationKey
        self.destinationDisplayName = destinationDisplayName
        self.matchedRuleName = matchedRuleName
        self.trace = trace
        self.elapsedMicroseconds = elapsedMicroseconds
    }
}

/// Lightweight ring-buffer for live routing logs (in-memory only) + opt-in 100-item history.
public final class HistoryStore: @unchecked Sendable {
    private let lock = NSLock()
    private var liveLog: [RoutingLogEntry] = []
    private var history: [RoutingLogEntry] = []
    private let historyURL: URL
    private let maxLiveEntries = 200
    private let maxHistoryEntries = 100
    public var onUpdate: (() -> Void)?

    public static var defaultHistoryURL: URL {
        ConfigStore.defaultConfigURL.deletingLastPathComponent().appendingPathComponent("history.json")
    }

    public init(historyURL: URL = HistoryStore.defaultHistoryURL, loadPersisted: Bool = false) {
        self.historyURL = historyURL
        if loadPersisted {
            loadFromDisk()
        }
    }

    public func record(_ entry: RoutingLogEntry, persistToHistory: Bool) {
        lock.lock()
        liveLog.insert(entry, at: 0)
        if liveLog.count > maxLiveEntries {
            liveLog.removeLast(liveLog.count - maxLiveEntries)
        }
        var snapshotToSave: [RoutingLogEntry]?
        if persistToHistory {
            history.insert(entry, at: 0)
            if history.count > maxHistoryEntries {
                history.removeLast(history.count - maxHistoryEntries)
            }
            snapshotToSave = history
        }
        lock.unlock()

        if let toSave = snapshotToSave {
            saveToDisk(toSave)
        }
        onUpdate?()
    }

    public func recentLogs() -> [RoutingLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return liveLog
    }

    public func historyEntries() -> [RoutingLogEntry] {
        lock.lock()
        defer { lock.unlock() }
        return history
    }

    public func clearLogs() {
        lock.lock()
        liveLog.removeAll()
        lock.unlock()
        onUpdate?()
    }

    public func clearHistory() {
        lock.lock()
        history.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: historyURL)
        onUpdate?()
    }

    public func loadFromDisk() {
        guard let data = try? Data(contentsOf: historyURL),
              let decoded = try? JSONDecoder().decode([RoutingLogEntry].self, from: data) else {
            return
        }
        lock.lock()
        history = Array(decoded.prefix(maxHistoryEntries))
        lock.unlock()
    }

    private func saveToDisk(_ entries: [RoutingLogEntry]) {
        do {
            let dir = historyURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entries)
            try data.write(to: historyURL, options: .atomic)
        } catch {
            // Non-fatal
        }
    }
}
