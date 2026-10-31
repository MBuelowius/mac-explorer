import Foundation
import UniformTypeIdentifiers

public struct FileEntry: Identifiable, Sendable, Equatable {
    public let url: URL
    public let id: String
    public let name: String
    public let isDirectory: Bool
    public let isPackage: Bool
    public let isSymbolicLink: Bool
    public let isPlaceholder: Bool
    public let size: Int64
    public let modified: Date
    public let created: Date
    public let kind: String
    public let typeIdentifier: String
    public let tags: [FileTag]
    public var canBrowse: Bool { isDirectory && !isPackage }
    fileprivate var sortTagName: String? {
        // Finder tag order and color do not define priority. Use the naturally first nonempty name.
        tags.lazy.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .min { $0.localizedStandardCompare($1) == .orderedAscending }
    }
    public func displayName(hidingExtension: Bool) -> String {
        hidingExtension && !isDirectory && !name.hasPrefix(".") ? url.deletingPathExtension().lastPathComponent : name
    }

    init(url: URL, id: String, name: String, isDirectory: Bool, isPackage: Bool,
         isSymbolicLink: Bool, isPlaceholder: Bool, size: Int64, modified: Date,
         created: Date, kind: String, typeIdentifier: String, tags: [FileTag]) {
        self.url = url
        self.id = id
        self.name = name
        self.isDirectory = isDirectory
        self.isPackage = isPackage
        self.isSymbolicLink = isSymbolicLink
        self.isPlaceholder = isPlaceholder
        self.size = size
        self.modified = modified
        self.created = created
        self.kind = kind
        self.typeIdentifier = typeIdentifier
        self.tags = tags
    }

    public init(url: URL) throws {
        let values = try url.resourceValues(forKeys: Set(Self.keys))
        self.url = url
        name = url.lastPathComponent
        isDirectory = values.isDirectory ?? false
        isPackage = values.isPackage ?? false
        isSymbolicLink = values.isSymbolicLink ?? false
        isPlaceholder = values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus != .current
        size = Int64(values.fileSize ?? 0)
        modified = values.contentModificationDate ?? .distantPast
        created = values.creationDate ?? .distantPast
        kind = values.localizedTypeDescription ?? (values.isDirectory == true ? "Folder" : "File")
        typeIdentifier = values.contentType?.identifier ?? UTType.data.identifier
        tags = (try? FileTags.read(url)) ?? []
        if let identity = values.fileResourceIdentifier, let volume = values.volumeIdentifier {
            id = "\(volume):\(identity)"
        } else {
            id = url.standardizedFileURL.path
        }
    }

    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .fileSizeKey,
        .contentModificationDateKey, .creationDateKey, .localizedTypeDescriptionKey,
        .contentTypeKey, .fileResourceIdentifierKey, .volumeIdentifierKey,
        .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey
    ]
}

public enum SortField: String, Codable, Sendable, CaseIterable {
    case name, modified, created, size, kind, tags, path
}

public enum KindFilter: String, Codable, Sendable, CaseIterable {
    case all = "All Kinds", folders = "Folders", documents = "Documents", images = "Images"

    func includes(_ entry: FileEntry) -> Bool {
        switch self {
        case .all: true
        case .folders: entry.canBrowse
        case .images: UTType(entry.typeIdentifier)?.conforms(to: .image) == true
        case .documents: !entry.isDirectory && UTType(entry.typeIdentifier)?.conforms(to: .image) != true
        }
    }
}

public struct BrowseOptions: Codable, Sendable, Equatable {
    public var showHidden = false
    public var foldersFirst = true
    public var sort: SortField = .name
    public var ascending = true
    public var query = ""
    public var recursive = false
    public var kind: KindFilter = .all
    public var modifiedWithinDays: Int? = nil
    public var tag: String? = nil
    public init() {}

    public func arrange(_ entries: [FileEntry]) -> [FileEntry] {
        let cutoff = modifiedWithinDays.map { Date().addingTimeInterval(-Double($0) * 86400) }
        return entries.filter {
            (query.isEmpty || $0.name.localizedStandardContains(query)) && kind.includes($0)
                && (cutoff == nil || $0.modified >= cutoff!)
                && (tag == nil || $0.tags.contains { $0.name == tag })
        }.sorted { a, b in
            if foldersFirst && a.canBrowse != b.canBrowse { return a.canBrowse }
            var comparison: ComparisonResult
            switch sort {
            case .name: comparison = a.name.localizedStandardCompare(b.name)
            case .kind: comparison = a.kind.localizedStandardCompare(b.kind)
            case .modified: comparison = a.modified == b.modified ? .orderedSame : (a.modified < b.modified ? .orderedAscending : .orderedDescending)
            case .created: comparison = a.created == b.created ? .orderedSame : (a.created < b.created ? .orderedAscending : .orderedDescending)
            case .size: comparison = a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .tags:
                let aTag = a.sortTagName, bTag = b.sortTagName
                // Keep untagged items last within each folder/file partition in either direction.
                if (aTag == nil) != (bTag == nil) { return aTag != nil }
                comparison = (aTag ?? "").localizedStandardCompare(bTag ?? "")
            case .path: comparison = a.url.standardizedFileURL.path.localizedStandardCompare(b.url.standardizedFileURL.path)
            }
            if comparison == .orderedSame { comparison = a.name.localizedStandardCompare(b.name) }
            if comparison == .orderedSame {
                let aPath = a.url.standardizedFileURL.path, bPath = b.url.standardizedFileURL.path
                comparison = aPath.localizedStandardCompare(bPath)
                // Recursive results can share names; literal paths also distinguish natural-sort equivalents.
                if comparison == .orderedSame { comparison = aPath.compare(bPath, options: .literal) }
            }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
    }
}

public struct DirectorySnapshot: Sendable {
    public let entries: [FileEntry]
    public let finished: Bool
    public let skipped: Int
}

public actor DirectoryReader {
    public init() {}

    public func read(_ url: URL, options: BrowseOptions,
                     receive: @Sendable (DirectorySnapshot) async -> Void) async throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey])
        guard values.isDirectory == true else { throw ExplorerError.notDirectory(url.path) }
        let immediate = try listing(url, showHidden: options.showHidden)
        var entries: [FileEntry] = []
        var skipped = 0
        var pending = immediate
        var cursor = 0
        while cursor < pending.count {
            try Task.checkCancellation()
            let child = pending[cursor]
            cursor += 1
            do {
                let entry = try FileEntry(url: child)
                entries.append(entry)
                if options.recursive && entry.canBrowse && !entry.isSymbolicLink {
                    do {
                        pending.append(contentsOf: try listing(child, showHidden: options.showHidden))
                    } catch { skipped += 1 }
                }
            } catch { skipped += 1 }
            if cursor % 250 == 0 {
                await receive(DirectorySnapshot(entries: options.arrange(entries), finished: false, skipped: skipped))
            }
        }
        try Task.checkCancellation()
        await receive(DirectorySnapshot(entries: options.arrange(entries), finished: true, skipped: skipped))
    }
    private func listing(_ folder: URL, showHidden: Bool) throws -> [URL] {
        try FilesNativeCore.enumerate(folder, showHidden: showHidden).filter { showHidden || (try? $0.resourceValues(forKeys: [.isHiddenKey]).isHidden) != true }
    }

    public func completions(for address: String) throws -> [URL] {
        let expanded = NSString(string: address).expandingTildeInPath
        let path = expanded.hasSuffix("/") ? expanded : NSString(string: expanded).deletingLastPathComponent
        let prefix = expanded.hasSuffix("/") ? "" : NSString(string: expanded).lastPathComponent
        let folder = URL(fileURLWithPath: path.isEmpty ? "/" : path)
        return try childFolders(in: folder).filter { $0.lastPathComponent.lowercased().hasPrefix(prefix.lowercased()) }.prefix(20).map { $0 }
    }

    public func childFolders(in folder: URL, showHidden: Bool = false) throws -> [URL] {
        try FileManager().contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey], options: showHidden ? [] : [.skipsHiddenFiles])
            .filter {
                guard let values = try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey]) else { return false }
                return values.isDirectory == true && values.isPackage != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public func resolveFolderAddress(_ address: String) throws -> URL {
        let url = try NavigationHistory.parse(address.trimmingCharacters(in: .whitespacesAndNewlines))
        var directory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) {
            guard directory.boolValue else { throw ExplorerError.notDirectory(url.path) }
            return url
        }
        let matches = try completions(for: url.path)
        guard matches.count == 1 else { throw ExplorerError.notDirectory(url.path) }
        return matches[0]
    }
}

public enum ExplorerError: LocalizedError, Sendable {
    case notDirectory(String), invalidAddress, invalidName, sameLocation, insideSource, changedSinceOperation, busy
    case verificationFailedOnVolumeWithoutPOSIXPermissions
    public var errorDescription: String? {
        switch self {
        case .notDirectory(let path): "The location is not a folder: \(path)"
        case .invalidAddress: "Enter an absolute path, a path beginning with ~/, or a local file:// URL."
        case .invalidName: "Use a name other than . or .., without a slash or null character."
        case .sameLocation: "The source and destination are the same item."
        case .insideSource: "A folder cannot be transferred into itself."
        case .changedSinceOperation: "The item could not be verified and was left in place."
        case .verificationFailedOnVolumeWithoutPOSIXPermissions: "The copied item could not be verified. The destination volume reports no support for setting or saving POSIX permissions."
        case .busy: "Another file operation is in progress."
        }
    }
}
