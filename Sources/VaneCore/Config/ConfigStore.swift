import Foundation

public final class ConfigStore: @unchecked Sendable {
    public let configURL: URL
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "dev.harshit.vane.config-io", qos: .utility)
    private var _config: VaneConfig
    private var _lastLoadError: String?
    private var lastKnownData: Data?
    private var dirMonitorSource: DispatchSourceFileSystemObject?
    private var fileMonitorSource: DispatchSourceFileSystemObject?
    private var monitoredFileInode: UInt64 = 0
    private var pendingReloadWorkItem: DispatchWorkItem?
    private var pendingNeedsDirRearm: Bool = false
    private var pendingNeedsFileRearm: Bool = false
    private var isWatching: Bool = false
    private var _onReload: ((VaneConfig) -> Void)?
    private var _onError: ((String) -> Void)?

    public var onReload: ((VaneConfig) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onReload
        }
        set {
            lock.lock()
            _onReload = newValue
            lock.unlock()
        }
    }

    public var onError: ((String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _onError
        }
        set {
            lock.lock()
            _onError = newValue
            lock.unlock()
        }
    }

    public var lastLoadError: String? {
        lock.lock()
        defer { lock.unlock() }
        return _lastLoadError
    }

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
        let snapshot: VaneConfig = ioQueue.sync {
            lock.lock()
            var copy = _config
            transform(&copy)
            _config = copy
            lock.unlock()
            saveOnIOQueue(copy)
            return copy
        }
        notifyReload(snapshot)
    }

    public func replace(_ newConfig: VaneConfig) {
        ioQueue.sync {
            lock.lock()
            _config = newConfig
            lock.unlock()
            saveOnIOQueue(newConfig)
        }
        notifyReload(newConfig)
    }

    private func notifyReload(_ cfg: VaneConfig) {
        let cb = onReload
        cb?(cfg)
    }

    private func notifyError(_ message: String) {
        let cb = onError
        cb?(message)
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
            lastKnownData = data
            _lastLoadError = nil
            lock.unlock()
        } catch {
            let backupName = backupCorruptConfigIfNeeded(errorDescription: error.localizedDescription)
            let message = "Failed to decode config.json (backed up to \(backupName)): \(error.localizedDescription)"
            lock.lock()
            _lastLoadError = message
            lock.unlock()
            notifyError(message)
        }
    }

    private func backupCorruptConfigIfNeeded(errorDescription: String) -> String {
        let fm = FileManager.default
        let dir = configURL.deletingLastPathComponent()
        guard let rawData = try? Data(contentsOf: configURL) else {
            return "unreadable"
        }

        // Reuse an existing identical backup instead of creating endless duplicate files.
        if let existing = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for candidate in existing where candidate.lastPathComponent.hasPrefix("config.corrupt-") && candidate.pathExtension == "json" {
                if let candidateData = try? Data(contentsOf: candidate), candidateData == rawData {
                    return candidate.lastPathComponent
                }
            }
        }

        let stamp = Int(Date().timeIntervalSince1970)
        var backup = dir.appendingPathComponent("config.corrupt-\(stamp).json")
        var counter = 1
        while fm.fileExists(atPath: backup.path) {
            backup = dir.appendingPathComponent("config.corrupt-\(stamp)-\(counter).json")
            counter += 1
        }
        try? rawData.write(to: backup, options: .atomic)
        return backup.lastPathComponent
    }

    public func save(_ cfg: VaneConfig) {
        ioQueue.sync {
            saveOnIOQueue(cfg)
        }
    }

    private func saveOnIOQueue(_ cfg: VaneConfig) {
        do {
            let dir = configURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(cfg)
            try data.write(to: configURL, options: .atomic)
            lock.lock()
            lastKnownData = data
            lock.unlock()
        } catch {
            notifyError("Failed to write config.json: \(error.localizedDescription)")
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

    /// Watches both parent directory (atomic renames/creates) and config.json itself
    /// (in-place truncate+write) via kqueue (zero polling, 0% CPU).
    public func startWatching() {
        ioQueue.sync {
            lock.lock()
            isWatching = true
            lock.unlock()
            armDirectoryWatcher()
            armFileWatcher()
        }
    }

    private func currentConfigInode() -> UInt64 {
        var st = stat()
        guard stat(configURL.path, &st) == 0 else { return 0 }
        return st.st_ino
    }

    private func armDirectoryWatcher() {
        stopDirectoryWatcherOnly()
        let dir = configURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .attrib, .delete, .revoke],
            queue: ioQueue
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            let rearmDir = flags.contains(.delete) || flags.contains(.revoke) || flags.contains(.rename)
            self.scheduleReloadCheck(rearmDir: rearmDir, rearmFile: true)
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }

        lock.lock()
        guard isWatching else {
            lock.unlock()
            source.cancel()
            source.resume()
            return
        }
        let displaced = dirMonitorSource
        dirMonitorSource = source
        lock.unlock()

        displaced?.cancel()
        source.resume()
    }

    private func armFileWatcher() {
        let inode = currentConfigInode()
        lock.lock()
        if inode != 0, fileMonitorSource != nil, monitoredFileInode == inode {
            lock.unlock()
            return
        }
        lock.unlock()

        stopFileWatcherOnly()
        guard inode != 0 else { return }
        let fd = open(configURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke],
            queue: ioQueue
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            let rearmFile = flags.contains(.delete) || flags.contains(.rename) || flags.contains(.revoke)
            self.scheduleReloadCheck(rearmDir: false, rearmFile: rearmFile)
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }

        lock.lock()
        guard isWatching else {
            lock.unlock()
            source.cancel()
            source.resume()
            return
        }
        let displaced = fileMonitorSource
        monitoredFileInode = inode
        fileMonitorSource = source
        lock.unlock()

        displaced?.cancel()
        source.resume()
    }

    public func stopWatching() {
        lock.lock()
        isWatching = false
        pendingReloadWorkItem?.cancel()
        pendingReloadWorkItem = nil
        pendingNeedsDirRearm = false
        pendingNeedsFileRearm = false
        let dirSource = dirMonitorSource
        let fileSource = fileMonitorSource
        dirMonitorSource = nil
        fileMonitorSource = nil
        monitoredFileInode = 0
        lock.unlock()
        dirSource?.cancel()
        fileSource?.cancel()
    }

    private func stopDirectoryWatcherOnly() {
        lock.lock()
        let source = dirMonitorSource
        dirMonitorSource = nil
        lock.unlock()
        source?.cancel()
    }

    private func stopFileWatcherOnly() {
        lock.lock()
        let source = fileMonitorSource
        fileMonitorSource = nil
        monitoredFileInode = 0
        lock.unlock()
        source?.cancel()
    }

    private func scheduleReloadCheck(rearmDir: Bool, rearmFile: Bool) {
        lock.lock()
        pendingNeedsDirRearm = pendingNeedsDirRearm || rearmDir
        pendingNeedsFileRearm = pendingNeedsFileRearm || rearmFile
        pendingReloadWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldRearmDir = self.isWatching && self.pendingNeedsDirRearm
            let shouldRearmFile = self.isWatching && self.pendingNeedsFileRearm
            self.pendingNeedsDirRearm = false
            self.pendingNeedsFileRearm = false
            self.lock.unlock()
            if shouldRearmDir {
                self.armDirectoryWatcher()
            }
            if shouldRearmFile {
                self.armFileWatcher()
            }
            self.handleDirectoryChange()
        }
        pendingReloadWorkItem = item
        lock.unlock()
        ioQueue.asyncAfter(deadline: .now() + 0.1, execute: item)
    }

    private func handleDirectoryChange() {
        guard FileManager.default.fileExists(atPath: configURL.path),
              let data = try? Data(contentsOf: configURL) else { return }

        lock.lock()
        if let known = lastKnownData, known == data {
            lock.unlock()
            return
        }
        lock.unlock()

        do {
            let decoded = try JSONDecoder().decode(VaneConfig.self, from: data)
            lock.lock()
            lastKnownData = data
            let changed = decoded != _config
            if changed { _config = decoded }
            lock.unlock()
            if changed {
                notifyReload(decoded)
            }
        } catch {
            notifyError("External config.json edit invalid (kept previous config): \(error.localizedDescription)")
        }
    }
}
