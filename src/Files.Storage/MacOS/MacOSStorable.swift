// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: IShellItem identity and display names -> filesystem URLs and localized URL resource values.
// The initializer is module-scoped and the closed hierarchy stores only immutable snapshots.
public class MacOSStorable: IMacOSStorable, Hashable, @unchecked Sendable {
    // macOS: Win32 file attributes -> URL directory, hidden, package, alias, symlink and tag resource values.
    public struct Attributes: Sendable {
        public let isDirectory: Bool
        public let isHidden: Bool
        public let isPackage: Bool
        public let isAlias: Bool
        public let isSymbolicLink: Bool
        public let tags: [String]
        public let isVolume: Bool

        public init(
            isDirectory: Bool = false, isHidden: Bool = false, isPackage: Bool = false,
            isAlias: Bool = false, isSymbolicLink: Bool = false, tags: [String] = [], isVolume: Bool = false
        ) {
            self.isDirectory = isDirectory
            self.isHidden = isHidden
            self.isPackage = isPackage
            self.isAlias = isAlias
            self.isSymbolicLink = isSymbolicLink
            self.tags = tags
            self.isVolume = isVolume
        }
    }

    static let resourceKeys: Set<URLResourceKey> = [
        .localizedNameKey, .localizedTypeDescriptionKey, .isDirectoryKey, .isHiddenKey,
        .isPackageKey, .isAliasFileKey, .isSymbolicLinkKey, .isVolumeKey, .tagNamesKey,
        .creationDateKey, .contentModificationDateKey, .contentAccessDateKey, .fileSizeKey
    ]

    public let url: URL
    public let attributes: Attributes
    public let displayName: String
    public let displayType: String?
    public let dateCreated: Date?
    public let dateModified: Date?
    public let dateAccessed: Date?
    public let size: Int64?
    public let targetPath: String?
    public var id: String { url.path }
    public var name: String { url.lastPathComponent }

    init(url: URL, values: URLResourceValues) {
        self.url = url
        attributes = Attributes(
            isDirectory: values.isDirectory == true && values.isSymbolicLink != true,
            isHidden: values.isHidden == true || url.lastPathComponent.hasPrefix("."),
            isPackage: values.isPackage == true, isAlias: values.isAliasFile == true,
            isSymbolicLink: values.isSymbolicLink == true, tags: values.tagNames ?? [],
            isVolume: values.isVolume == true
        )
        displayName = values.localizedName ?? url.lastPathComponent
        displayType = values.localizedTypeDescription
        dateCreated = values.creationDate
        dateModified = values.contentModificationDate
        dateAccessed = values.contentAccessDate
        size = values.fileSize.map(Int64.init)
        // macOS: Win32 reparse-point and Shell link targets -> POSIX symlink destinations and Finder alias URLs.
        if attributes.isSymbolicLink, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            targetPath = URL(fileURLWithPath: target, relativeTo: url.deletingLastPathComponent()).path
        } else if attributes.isAlias {
            targetPath = (try? URL(resolvingAliasFileAt: url, options: [.withoutUI, .withoutMounting]))?.path
        } else {
            targetPath = nil
        }
    }

    static func parse(_ url: URL) throws -> MacOSStorable {
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme, userInfo: [NSURLErrorKey: url]) }
        let values = try url.resourceValues(forKeys: resourceKeys)
        guard values.isDirectory != nil else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: url])
        }
        if values.isDirectory == true && values.isSymbolicLink != true {
            return MacOSFolder(url: url, values: values)
        }
        return MacOSFile(url: url, values: values)
    }

    @concurrent
    public static func tryParse(_ url: URL) async throws -> MacOSStorable? {
        try Task.checkCancellation()
        return try? parse(url)
    }

    public func getParentAsync() async throws -> (any IFolder)? {
        try Task.checkCancellation()
        guard url.path != "/" else { return nil }
        return try await MacOSStorageService().getFolderAsync(url.deletingLastPathComponent().path)
    }

    public static func == (lhs: MacOSStorable, rhs: MacOSStorable) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
