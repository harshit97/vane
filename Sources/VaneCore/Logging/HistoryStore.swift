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
    private let ioQueue = DispatchQueue(label: "dev.harshit.vane.history-io", qos: .utility)
    private var liveLog: [RoutingLogEntry] = []
    private var history: [RoutingLogEntry] = []
    private var generation: UInt64 = 0
    private let historyURL: URL
    private let maxLiveEntries = 200
    private let maxHistoryEntries = 100
    private var _onUpdate: (() -> Void)?

    public var onUpdate: (() -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onUpdate
        }
        set {
            lock.lock()
            _onUpdate = newValue
            lock.unlock()
        }
    }

    /// Stored in a sibling `History/` subdirectory so history writes never wake `ConfigStore`'s directory kqueue watcher.
    public static var defaultHistoryURL: URL {
        ConfigStore.defaultConfigURL
            .deletingLastPathComponent()
            .appendingPathComponent("History/history.json")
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
        var writeGeneration: UInt64 = 0
        if persistToHistory {
            history.insert(entry, at: 0)
            if history.count > maxHistoryEntries {
                history.removeLast(history.count - maxHistoryEntries)
            }
            generation &+= 1
            snapshotToSave = history
            writeGeneration = generation
        }
        let callback = _onUpdate
        lock.unlock()

        if let toSave = snapshotToSave {
            ioQueue.async { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let currentGen = self.generation
                self.lock.unlock()
                guard currentGen == writeGeneration else { return }
                self.saveToDiskOnIOQueue(toSave)
            }
        }
        callback?()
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
        let callback = _onUpdate
        lock.unlock()
        callback?()
    }

    public func clearHistory() {
        lock.lock()
        history.removeAll()
        generation &+= 1
        let callback = _onUpdate
        lock.unlock()
        ioQueue.sync {
            try? FileManager.default.removeItem(at: historyURL)
        }
        callback?()
    }

    /// Waits for pending serialized disk operations to complete.
    public func flush() {
        ioQueue.sync {}
    }

    public func loadFromDisk() {
        let data: Data? = ioQueue.sync {
            try? Data(contentsOf: historyURL)
        }
        guard let data else { return }
        let decoded = Self.decodeEntriesLossy(from: data)
        lock.lock()
        history = Array(decoded.prefix(maxHistoryEntries))
        lock.unlock()
    }

    private static func decodeEntriesLossy(from data: Data) -> [RoutingLogEntry] {
        let decoder = JSONDecoder()
        if let decoded = try? decoder.decode([RoutingLogEntry].self, from: data) {
            return decoded
        }
        guard let rawArray = (try? JSONSerialization.jsonObject(with: data)) as? [Any] else {
            return []
        }
        var results: [RoutingLogEntry] = []
        results.reserveCapacity(rawArray.count)
        for element in rawArray {
            guard JSONSerialization.isValidJSONObject(element),
                  let elementData = try? JSONSerialization.data(withJSONObject: element),
                  let entry = try? decoder.decode(RoutingLogEntry.self, from: elementData) else {
                continue
            }
            results.append(entry)
        }
        return results
    }

    private func saveToDiskOnIOQueue(_ entries: [RoutingLogEntry]) {
        do {
            let dir = historyURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let data = try JSONEncoder().encode(entries)
            try data.write(to: historyURL, options: .atomic)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600],
                ofItemAtPath: historyURL.path
            )
        } catch {
            // Non-fatal
        }
    }
}
