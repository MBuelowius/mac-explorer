// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Darwin
import FilesShared
import Foundation

@MainActor
final class ServerSettingsDatabase: IJsonSettingsDatabase {
    let changed = PassthroughSubject<SettingChangedEventArgs, Never>()

    private let file: URL
    private let serializer = DefaultJsonSettingsSerializer()
    private let logger = FileLoggerProvider().createLogger("Settings")
    private var values: [String: JSONElement] = [:]
    private var pendingDefaults: [String: JSONElement] = [:]
    private var defaultsFlush: Task<Void, Never>?
    private var watcher: (any DispatchSourceFileSystemObject)?

    // macOS: the packaged app's LocalFolder and Windows settings server -> Application Support with a local JSON store.
    static var settingsDirectory: URL {
        URL.applicationSupportDirectory
            .appending(path: Bundle.main.bundleIdentifier ?? "MacExplorer", directoryHint: .isDirectory)
            .appending(path: "settings", directoryHint: .isDirectory)
    }

    init(fileName: String, directory: URL) {
        file = directory.appending(path: fileName, directoryHint: .notDirectory)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            values = try readFile()
        } catch {
            logger.error("Could not load settings: \(error.localizedDescription, privacy: .private)")
        }
        watchDirectory(directory)
    }

    isolated deinit {
        defaultsFlush?.cancel()
        watcher?.cancel()
    }

    func getValue<Value: Codable>(_ key: String, defaultValue: () -> Value) -> Value {
        if let element = values[key] ?? pendingDefaults[key] {
            return (try? serializer.deserializeFromElement(Value.self, element)) ?? defaultValue()
        }

        let fallback = defaultValue()
        pendingDefaults[key] = try? serializer.serializeToElement(fallback)
        if defaultsFlush == nil {
            defaultsFlush = Task { [weak self] in
                guard (try? await Task.sleep(for: .seconds(2))) != nil else { return }
                _ = self?.flushSettings()
            }
        }
        return fallback
    }

    func setValue<Value: Encodable>(_ key: String, _ newValue: Value) -> Bool {
        guard let element = try? serializer.serializeToElement(newValue) else { return false }
        var didChange = false
        return update { settings in
            didChange = settings[key] != element
            settings[key] = element
        } && didChange
    }

    func removeKey(_ key: String) -> Bool {
        var didRemove = false
        return update { settings in
            didRemove = settings.removeValue(forKey: key) != nil
        } && didRemove
    }

    func flushSettings() -> Bool {
        defaultsFlush?.cancel()
        defaultsFlush = nil
        return pendingDefaults.isEmpty || update { _ in }
    }

    func importSettings(_ values: [String: JSONElement]) -> Bool {
        let oldDefaults = pendingDefaults
        pendingDefaults.removeAll()
        if update({ $0 = values }) { return true }
        pendingDefaults = oldDefaults
        return false
    }

    func exportSettings() -> [String: JSONElement] {
        values
    }

    private func readFile() throws -> [String: JSONElement] {
        do {
            let data = try Data(contentsOf: file)
            return data.isEmpty ? [:] : try serializer.decodeObject(data)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return [:]
        }
    }

    func update(_ change: (inout [String: JSONElement]) throws -> Void) -> Bool {
        do {
            // macOS: the server's cross-process file lease and rename -> flock and Foundation atomic writes.
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let descriptor = open(file.appendingPathExtension("lock").path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
            guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            defer { close(descriptor) }
            guard flock(descriptor, LOCK_EX) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }

            let disk = try readFile()
            var updated = disk
            updated.merge(pendingDefaults, uniquingKeysWith: { current, _ in current })
            try change(&updated)
            if updated != disk {
                try serializer.encodeObject(updated).write(to: file, options: .atomic)
            }
            pendingDefaults.removeAll()
            if updated != values { values = updated }
            return true
        } catch {
            logger.error("Could not write settings: \(error.localizedDescription, privacy: .private)")
            return false
        }
    }

    private func watchDirectory(_ directory: URL) {
        // macOS: Windows FileSystemWatcher settings notifications -> a DispatchSource for atomic replacements.
        let descriptor = open(directory.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: .write, queue: .main
        )
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.reload() }
        }
        source.setCancelHandler { close(descriptor) }
        watcher = source
        source.resume()
    }

    private func reload() {
        guard let fresh = try? readFile(), fresh != values else { return }
        let previous = values
        values = fresh
        for key in Set(previous.keys).union(fresh.keys) where previous[key] != fresh[key] {
            changed.send(SettingChangedEventArgs(settingName: key, newValue: fresh[key]))
        }
    }
}
