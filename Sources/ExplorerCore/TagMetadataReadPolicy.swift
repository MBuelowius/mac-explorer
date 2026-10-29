import Darwin
import Foundation

// Public path and URL metadata only. A local volume does not prove every file provider is local.
// https://developer.apple.com/documentation/foundation/urlresourcekey/isubiquitousitemkey
// https://developer.apple.com/documentation/foundation/urlresourcekey/tagnameskey
struct TagMetadataReadPolicy: Sendable {
    struct Location: Sendable {
        var isDirectory: Bool?
        var isLocalVolume: Bool?
        var isUbiquitous: Bool?
        var isSymbolicLink: Bool?
    }

    enum Candidate: Sendable {
        case tags([String])
        case excluded(TagMetadataQuery.Exclusion)
    }

    struct Root: Sendable {
        let logicalURL: URL
        let physicalURL: URL
    }

    let location: @Sendable (URL) async throws -> Location
    let physicalURL: @Sendable (URL) async throws -> URL
    let tagNames: @Sendable (URL) async throws -> [String]?

    func validateRoot(_ url: URL) async throws -> Root {
        let values: Location
        do {
            values = try await location(url)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TagMetadataQuery.Failure.unavailableRootMetadata(url)
        }
        if values.isUbiquitous == true { throw TagMetadataQuery.Failure.ubiquitousRoot(url) }
        if values.isLocalVolume == false { throw TagMetadataQuery.Failure.nonlocalRoot(url) }
        if values.isDirectory == false || values.isSymbolicLink == true {
            throw TagMetadataQuery.Failure.invalidRoot(url)
        }
        guard values.isDirectory == true, values.isLocalVolume == true,
              values.isUbiquitous == false, values.isSymbolicLink == false else {
            throw TagMetadataQuery.Failure.unavailableRootMetadata(url)
        }
        do {
            try Task.checkCancellation()
            // Capture this anchor once. Resolving the root again during candidate inspection
            // could silently adopt a replacement symlink's target as a new search scope.
            return Root(logicalURL: url, physicalURL: try await physicalURL(url))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw TagMetadataQuery.Failure.unavailableRootMetadata(url)
        }
    }

    func candidate(_ url: URL, in roots: [Root], isCancelled: @Sendable () -> Bool) async throws -> Candidate {
        try Task.checkCancellation()
        if isCancelled() { throw CancellationError() }
        let values = try await location(url)
        try Task.checkCancellation()
        if isCancelled() { throw CancellationError() }
        if values.isUbiquitous == true { return .excluded(.ubiquitousItem) }
        if values.isLocalVolume == false { return .excluded(.nonlocalVolume) }
        // Do not follow a symbolic-link candidate to metadata outside the selected scope.
        if values.isSymbolicLink == true { return .excluded(.symbolicLink) }
        guard values.isUbiquitous == false, values.isLocalVolume == true,
              values.isSymbolicLink == false else { return .excluded(.unavailableMetadata) }
        let resolved = try await physicalURL(url)
        try Task.checkCancellation()
        if isCancelled() { throw CancellationError() }
        guard roots.contains(where: {
            Self.contains(url, in: $0.logicalURL) && Self.contains(resolved, in: $0.physicalURL)
        }) else { return .excluded(.outsideRoots) }
        // Use the checked physical path for tags, but leave the result's logical URL intact.
        // Locality, resolution and tag access are separate path calls: a rename/symlink/mount
        // change between them is still possible. This is not atomic filesystem authorization.
        guard let names = try await tagNames(resolved) else { return .excluded(.unavailableMetadata) }
        try Task.checkCancellation()
        if isCancelled() { throw CancellationError() }
        return .tags(names)
    }

    static func contains(_ url: URL, in root: URL) -> Bool {
        let path = root.path
        let rootPath = path != "/" && path.hasSuffix("/") ? String(path.dropLast()) : path
        return url.path == rootPath || url.path.hasPrefix(rootPath == "/" ? "/" : rootPath + "/")
    }

    static let native = TagMetadataReadPolicy(location: readLocation, physicalURL: resolvePath, tagNames: readTagNames)

    // Keep synchronous path/resource reads off the query's main run loop. Cancellation
    // prevents the next read; it cannot interrupt an OS metadata call already in progress.
    @concurrent private static func readLocation(_ url: URL) async throws -> Location {
        try Task.checkCancellation()
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [
            .isDirectoryKey, .volumeIsLocalKey, .isUbiquitousItemKey, .isSymbolicLinkKey
        ])
        try Task.checkCancellation()
        // Local non-iCloud URLs can omit this optional resource value. FileManager's
        // public ubiquity predicate supplies the corresponding Boolean without contents.
        let ubiquitous = values.isUbiquitousItem ?? FileManager.default.isUbiquitousItem(at: fresh)
        return Location(isDirectory: values.isDirectory, isLocalVolume: values.volumeIsLocal,
                        isUbiquitous: ubiquitous, isSymbolicLink: values.isSymbolicLink)
    }

    @concurrent private static func resolvePath(_ url: URL) async throws -> URL {
        try Task.checkCancellation()
        // Unlike resolvingSymlinksInPath(), public POSIX realpath fails when any component
        // cannot be resolved, instead of leaving an unresolved symlink in the checked path.
        guard let resolved = url.path.withCString({ realpath($0, nil) }) else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { free(resolved) }
        try Task.checkCancellation()
        return URL(fileURLWithPath: String(cString: resolved), isDirectory: url.hasDirectoryPath)
    }

    @concurrent private static func readTagNames(_ url: URL) async throws -> [String]? {
        try Task.checkCancellation()
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let names = try fresh.resourceValues(forKeys: [.tagNamesKey]).tagNames
        try Task.checkCancellation()
        return names
    }
}
