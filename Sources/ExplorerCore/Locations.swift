import Foundation

public struct CloudDrive: Identifiable, Sendable, Equatable {
    public let url: URL
    public let title: String
    public var id: String { url.path }

    public static func discover(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> [CloudDrive] {
        let files = FileManager.default
        let storage = home.appendingPathComponent("Library/CloudStorage", isDirectory: true)
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        var drives: [CloudDrive] = []
        var directory: ObjCBool = false
        if files.fileExists(atPath: iCloud.path, isDirectory: &directory), directory.boolValue {
            drives.append(CloudDrive(url: iCloud, title: "iCloud Drive"))
        }
        if files.fileExists(atPath: storage.path, isDirectory: &directory), directory.boolValue {
            for url in try files.contentsOfDirectory(at: storage, includingPropertiesForKeys: [.isDirectoryKey, .localizedNameKey], options: [.skipsHiddenFiles]) {
                guard files.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue else { continue }
                let name = (try url.resourceValues(forKeys: [.localizedNameKey])).localizedName ?? url.lastPathComponent
                drives.append(CloudDrive(url: url, title: name.replacingOccurrences(of: "OneDrive-", with: "OneDrive · ")
                    .replacingOccurrences(of: "GoogleDrive-", with: "Google Drive · ")))
            }
        }
        let dropbox = home.appendingPathComponent("Dropbox", isDirectory: true)
        if files.fileExists(atPath: dropbox.path, isDirectory: &directory), directory.boolValue,
           !drives.contains(where: { $0.url.resolvingSymlinksInPath() == dropbox.resolvingSymlinksInPath() }) {
            drives.append(CloudDrive(url: dropbox, title: "Dropbox"))
        }
        return drives.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

public struct MountedVolume: Identifiable, Sendable, Equatable {
    public let url: URL
    public let title: String
    public let canEject: Bool
    public let isLocal: Bool
    public let totalCapacity: Int64?
    public let availableCapacity: Int64?
    public var id: String { url.path }

    public init(url: URL) {
        self.url = url
        let values = try? url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeIsEjectableKey,
            .volumeIsRemovableKey, .volumeIsInternalKey, .volumeIsLocalKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey])
        title = values?.volumeLocalizedName ?? url.lastPathComponent
        canEject = url.path != "/" && (values?.volumeIsEjectable == true || values?.volumeIsRemovable == true || values?.volumeIsInternal == false)
        isLocal = values?.volumeIsLocal != false
        totalCapacity = values?.volumeTotalCapacity.map(Int64.init)
        availableCapacity = values?.volumeAvailableCapacity.map(Int64.init)
    }

    public static func mounted() -> [MountedVolume] {
        (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeLocalizedNameKey], options: [.skipHiddenVolumes]) ?? [])
            .map { MountedVolume(url: $0) }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

extension URL {
    public func isWithin(_ directory: URL) -> Bool {
        let path = standardizedFileURL.path
        let root = directory.standardizedFileURL.path
        return path == root || path.hasPrefix(root == "/" ? "/" : root + "/")
    }
}
