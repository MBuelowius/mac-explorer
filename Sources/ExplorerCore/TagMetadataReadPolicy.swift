import Foundation

// Public URL metadata only. A local volume does not prove that every file provider is local.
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

    let location: @Sendable (URL) async throws -> Location
    let tagNames: @Sendable (URL) async throws -> [String]?

    func validateRoot(_ url: URL) async throws {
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
    }

    func candidate(_ url: URL, isCancelled: @Sendable () -> Bool) async throws -> Candidate {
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
        guard let names = try await tagNames(url) else { return .excluded(.unavailableMetadata) }
        try Task.checkCancellation()
        if isCancelled() { throw CancellationError() }
        return .tags(names)
    }

    static let native = TagMetadataReadPolicy(location: readLocation, tagNames: readTagNames)

    // Keep synchronous Foundation resource reads off the query's main run loop. Cancellation
    // prevents the next read; it cannot interrupt a resourceValues call already inside macOS.
    @concurrent private static func readLocation(_ url: URL) async throws -> Location {
        try Task.checkCancellation()
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [
            .isDirectoryKey, .volumeIsLocalKey, .isUbiquitousItemKey, .isSymbolicLinkKey
        ])
        try Task.checkCancellation()
        return Location(isDirectory: values.isDirectory, isLocalVolume: values.volumeIsLocal,
                        isUbiquitous: values.isUbiquitousItem, isSymbolicLink: values.isSymbolicLink)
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
