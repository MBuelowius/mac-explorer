// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: IShellItem identity and display names -> filesystem URLs and localized URL resource values.
// The initializer is module-scoped and the closed hierarchy stores only immutable snapshots.
public class MacOSStorable: IMacOSStorable, Hashable, @unchecked Sendable {
    // macOS: Win32 file attributes -> URL directory, hidden, package, alias, symlink and volume resource values.
    public struct Attributes: Sendable {
        public let isDirectory: Bool
        public let isHidden: Bool
        public let isPackage: Bool
        public let isAlias: Bool
        public let isSymbolicLink: Bool
        public let isVolume: Bool

        public init(
            isDirectory: Bool = false, isHidden: Bool = false, isPackage: Bool = false,
            isAlias: Bool = false, isSymbolicLink: Bool = false, isVolume: Bool = false
        ) {
            self.isDirectory = isDirectory
            self.isHidden = isHidden
            self.isPackage = isPackage
            self.isAlias = isAlias
            self.isSymbolicLink = isSymbolicLink
            self.isVolume = isVolume
        }
    }

    // macOS: no tagNamesKey: it follows symlinks, and on /home -> autofs it never returns. Tags are read from the raw
    // attribute without following links, off the main actor, by the app's listing.
    static let resourceKeys: Set<URLResourceKey> = [
        .localizedNameKey, .localizedTypeDescriptionKey, .isDirectoryKey, .isHiddenKey,
        .isPackageKey, .isAliasFileKey, .isSymbolicLinkKey, .isVolumeKey,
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
            isSymbolicLink: values.isSymbolicLink == true, isVolume: values.isVolume == true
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

    // macOS: reading the contents or attributes of an autofs mount point (/System/Volumes/Data/home, /net) blocks
    // until the automounter answers, which can be never. Finder hides them, so listings skip them; statfs stays fast.
    // ponytail: hides every autofs root, browsable ones too; check MNT_DONTBROWSE if one should show.
    public static func isAutomountPoint(_ path: String) -> Bool {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return false }
        return withUnsafeBytes(of: info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) } == "autofs"
    }

    public static func == (lhs: MacOSStorable, rhs: MacOSStorable) -> Bool { lhs.id == rhs.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
