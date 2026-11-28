import Foundation

public final class ConfigStore: @unchecked Sendable {
    public let configURL: URL
    private let lock = NSLock()
    private var _config: VaneConfig
    private var fileMonitorSource: DispatchSourceFileSystemObject?
    private var monitoredFD: Int32 = -1
    private var lastWriteTimestamp: Date = .distantPast
    public var onReload: ((VaneConfig) -> Void)?
    public var onError: ((String) -> Void)?

    public static var defaultConfigURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("Vane/config.json")
    }

    public init(configURL: URL = ConfigStore.defaultConfigURL) {
        self.configURL = configURL
        self._config = VaneConfig()
        loadInitial()
    }

    deinit {
        stopWatching()
    }

    public var config: VaneConfig {
        lock.lock()
        defer { lock.unlock() }
        return _config
    }

    public func update(_ transform: (inout VaneConfig) -> Void) {
        lock.lock()
        var copy = _config
        transform(&copy)
        _config = copy
        lock.unlock()
        save(copy)
        onReload?(copy)
    }

    public func replace(_ newConfig: VaneConfig) {
        lock.lock()
        _config = newConfig
        lock.unlock()
        save(newConfig)
        onReload?(newConfig)
    }

    private func loadInitial() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: configURL.path) else {
            return
        }
        do {
            let data = try Data(contentsOf: configURL)
            let decoder = JSONDecoder()
            let decoded = try decoder.decode(VaneConfig.self, from: data)
            lock.lock()
            _config = decoded
            lock.unlock()
        } catch {
            // Preserve corrupt file rather than overwriting user settings
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = configURL.deletingLastPathComponent()
                .appendingPathComponent("config.corrupt-\(stamp).json")
            try? fm.copyItem(at: configURL, to: backup)
            onError?("Failed to decode config.json (backed up to \(backup.lastPathComponent)): \(error.localizedDescription)")
        }
    }

    public func save(_ cfg: VaneConfig) {
        do {
            let dir = configURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(cfg)
            lock.lock()
            lastWriteTimestamp = Date()
            lock.unlock()
            try data.write(to: configURL, options: .atomic)
        } catch {
            onError?("Failed to write config.json: \(error.localizedDescription)")
        }
    }

    public func exportJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(config)
    }

    public func importJSON(_ data: Data) throws {
        let decoded = try JSONDecoder().decode(VaneConfig.self, from: data)
        replace(decoded)
    }

    /// Watches parent directory via kqueue (zero polling, 0% CPU) for external edits to config.json.
    public func startWatching() {
        stopWatching()
        let dir = configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }
        monitoredFD = fd
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .attrib],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            self?.handleDirectoryChange()
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        fileMonitorSource = source
        source.resume()
    }

    public func stopWatching() {
        fileMonitorSource?.cancel()
        fileMonitorSource = nil
        monitoredFD = -1
    }

    private func handleDirectoryChange() {
        lock.lock()
        let recentlyWrote = Date().timeIntervalSince(lastWriteTimestamp) < 0.5
        lock.unlock()
        if recentlyWrote { return }
        guard FileManager.default.fileExists(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL) else { return }
        do {
            let decoded = try JSONDecoder().decode(VaneConfig.self, from: data)
            lock.lock()
            let changed = decoded != _config
            if changed { _config = decoded }
            lock.unlock()
            if changed {
                onReload?(decoded)
            }
        } catch {
            onError?("External config.json edit invalid (kept previous config): \(error.localizedDescription)")
        }
    }
}
