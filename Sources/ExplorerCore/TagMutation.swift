import Darwin
import Foundation

extension FileTags {
    public enum RawAttribute: Codable, Equatable, Sendable {
        case absent
        case present(Data)

        var tags: [FileTag] {
            get throws {
                switch self {
                case .absent: return []
                case .present(let data): return try FileTags.decode(data)
                }
            }
        }
    }

    public struct Identity: Codable, Equatable, Sendable {
        let device: Int32
        let inode: UInt64
        let type: UInt16
        let birthSeconds: Int64
        let birthNanoseconds: Int64
        let generation: UInt32
    }

    public struct Snapshot: Codable, Sendable {
        public let logicalURL: URL
        public let identity: Identity
        public let raw: RawAttribute
        public let tags: [FileTag]
    }
}

/// Anchors constrain only explicitly captured targets; they never authorize traversal.
public struct TagMutationScope: Codable, Sendable {
    struct Anchor: Codable, Sendable {
        let logical: URL
        let physical: URL
    }
    let roots: [Anchor]
    let exclusions: [Anchor]
    let recognizedRoots: [URL]
}

public struct TagChange: Sendable {
    public let snapshot: FileTags.Snapshot
    public let replacement: [FileTag]
    fileprivate let exactReplacement: Data?

    public init(snapshot: FileTags.Snapshot, replacement: [FileTag]) {
        self.snapshot = snapshot
        self.replacement = replacement
        exactReplacement = nil
    }

    private init(snapshot: FileTags.Snapshot, replacement: [FileTag], exactReplacement: Data) {
        self.snapshot = snapshot
        self.replacement = replacement
        self.exactReplacement = exactReplacement
    }

    public static func removing(_ name: String, from snapshot: FileTags.Snapshot) throws -> TagChange? {
        guard case .present(let data) = snapshot.raw else { return nil }
        guard data.count <= TagMutationIO.maximumBytes else { throw TagMutationFailure.oversizedAttribute }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let values = try PropertyListSerialization.propertyList(from: data, format: &format) as? [String] else {
            throw CocoaError(.propertyListReadCorrupt)
        }
        let remaining = values.filter {
            String($0.split(separator: "\n", omittingEmptySubsequences: false)[0]) != name
        }
        guard remaining.count != values.count else { return nil }
        // Preserve surviving encoded strings, including duplicates and unfamiliar color suffixes.
        let encoded = try PropertyListSerialization.data(fromPropertyList: remaining,
            format: format == .xml ? .xml : .binary, options: 0)
        return TagChange(snapshot: snapshot, replacement: try FileTags.decode(encoded), exactReplacement: encoded)
    }
}

public enum TagMutationOutcome: String, Codable, Sendable {
    case changed, unchanged, rejectedConflict, failedBeforeWrite, cancelledBeforeWrite
    case writeSucceededUnverified
}

public struct TagMutationReceipt: Codable, Sendable {
    public let snapshot: FileTags.Snapshot
    public let scope: TagMutationScope
    public let expectedPoststate: FileTags.RawAttribute
    public let verified: Bool
}

public struct TagMutationResult: Sendable {
    public let outcome: TagMutationOutcome
    public let receipt: TagMutationReceipt?
    public let message: String?
}

public enum TagMutationFailure: Error, Sendable {
    case excluded, unavailableMetadata, outsideScope, symbolicLink, unsupportedType
    case multipleLinks, changedIdentity, changedAttribute, oversizedAttribute, unstableAttribute
    case mixedUndoGroup
}

// This seam is tag-specific: no contents, enumeration, fingerprint, or arbitrary attribute API.
struct TagMutationIO: Sendable {
    struct Status: Sendable {
        let identity: FileTags.Identity
        let links: UInt16

        func validate() throws {
            guard identity.type == UInt16(S_IFREG) || identity.type == UInt16(S_IFDIR) else {
                throw TagMutationFailure.unsupportedType
            }
            if identity.type == UInt16(S_IFREG), links != 1 { throw TagMutationFailure.multipleLinks }
        }
    }
    let open: @Sendable (URL) throws -> Int32
    let close: @Sendable (Int32) -> Void
    let status: @Sendable (Int32) throws -> Status
    let pathStatus: @Sendable (URL) throws -> Status
    let read: @Sendable (Int32) throws -> FileTags.RawAttribute
    let write: @Sendable (Int32, FileTags.RawAttribute, FileTags.RawAttribute) throws -> Void

    static let maximumBytes = 1_048_576

    private static func failure() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

    private static func status(_ value: stat) -> Status {
        Status(identity: FileTags.Identity(device: value.st_dev, inode: value.st_ino,
            type: value.st_mode & UInt16(S_IFMT), birthSeconds: Int64(value.st_birthtimespec.tv_sec),
            birthNanoseconds: Int64(value.st_birthtimespec.tv_nsec), generation: value.st_gen), links: value.st_nlink)
    }

    static func readAttribute(_ read: (UnsafeMutableRawPointer?, Int) throws -> Int) throws -> FileTags.RawAttribute {
        // Only an initial ENOATTR means absent; instability must never become an empty snapshot.
        for attempt in 0..<3 {
            let size: Int
            do { size = try read(nil, 0) }
            catch let error as POSIXError where error.code == .ENOATTR {
                if attempt == 0 { return .absent }
                throw TagMutationFailure.unstableAttribute
            }
            guard size >= 0, size <= maximumBytes else { throw TagMutationFailure.oversizedAttribute }
            let capacity = max(1, size)
            var data = Data(count: capacity)
            let count: Int
            do { count = try data.withUnsafeMutableBytes { try read($0.baseAddress, capacity) } }
            catch let error as POSIXError where error.code == .ERANGE { continue }
            catch let error as POSIXError where error.code == .ENOATTR { throw TagMutationFailure.unstableAttribute }
            guard count == size else { throw TagMutationFailure.unstableAttribute }
            data.count = count
            return .present(data)
        }
        throw TagMutationFailure.unstableAttribute
    }

    static let native = TagMutationIO(open: { url in
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw failure() }
        return fd
    }, close: { _ = Darwin.close($0) }, status: { fd in
        var value = stat()
        guard fstat(fd, &value) == 0 else { throw failure() }
        return status(value)
    }, pathStatus: { url in
        var value = stat()
        guard lstat(url.path, &value) == 0 else { throw failure() }
        return status(value)
    }, read: { fd in
        try readAttribute { buffer, capacity in
            let count = fgetxattr(fd, FileTags.attribute, buffer, capacity, 0, 0)
            guard count >= 0 else { throw failure() }
            return count
        }
    }, write: { fd, old, new in
        let result: Int32
        switch new {
        case .absent:
            result = fremovexattr(fd, FileTags.attribute, 0)
        case .present(let data):
            let options = old == .absent ? XATTR_CREATE : XATTR_REPLACE
            result = data.withUnsafeBytes { fsetxattr(fd, FileTags.attribute, $0.baseAddress, data.count, 0, options) }
        }
        guard result == 0 else { throw failure() }
    })
}

public struct TagMutationEngine: Sendable {
    private let policy: TagMetadataReadPolicy
    private let io: TagMutationIO
    private let recognizedLocations: [URL]

    public init() { policy = .native; io = .native; recognizedLocations = Self.recognizedRoots }
    init(policy: TagMetadataReadPolicy, io: TagMutationIO, recognizedRoots: [URL]? = nil) {
        self.policy = policy
        self.io = io
        recognizedLocations = recognizedRoots ?? Self.recognizedRoots
    }

    private static var recognizedRoots: [URL] {
        ["Library/CloudStorage", "Library/Mobile Documents", "Dropbox"].map {
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true).standardizedFileURL
        }
    }

    private func resolvedRecognizedRoots() async throws -> [URL] {
        var roots = recognizedLocations.map(\.standardizedFileURL)
        for logical in recognizedLocations {
            try Task.checkCancellation()
            do {
                roots.append(try await policy.physicalURL(logical))
            } catch let error as POSIXError where error.code == .ENOENT || error.code == .ENOTDIR {
                continue
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw TagMutationFailure.unavailableMetadata
            }
        }
        return Array(Set(roots)).sorted { $0.absoluteString < $1.absoluteString }
    }

    public func captureScope(roots: [URL], excludedRoots: [URL]) async throws -> TagMutationScope {
        let recognized = try await resolvedRecognizedRoots()
        var exclusions: [TagMutationScope.Anchor] = []
        for url in excludedRoots {
            guard url.isFileURL else { throw TagMutationFailure.outsideScope }
            let logical = url.standardizedFileURL
            exclusions.append(.init(logical: logical, physical: try await policy.physicalURL(logical)))
        }
        var anchors: [TagMutationScope.Anchor] = []
        for url in roots {
            guard url.isFileURL else { throw TagMutationFailure.outsideScope }
            let logical = url.standardizedFileURL
            guard !recognized.contains(where: { TagMetadataReadPolicy.contains(logical, in: $0) }),
                  !exclusions.contains(where: { TagMetadataReadPolicy.contains(logical, in: $0.logical) }) else {
                throw TagMutationFailure.excluded
            }
            let root = try await policy.validateRoot(logical)
            guard !recognized.contains(where: { TagMetadataReadPolicy.contains(root.physicalURL, in: $0) }),
                  !exclusions.contains(where: { TagMetadataReadPolicy.contains(root.physicalURL, in: $0.physical) }) else {
                throw TagMutationFailure.excluded
            }
            anchors.append(.init(logical: logical, physical: root.physicalURL))
        }
        guard !anchors.isEmpty else { throw TagMutationFailure.outsideScope }
        return TagMutationScope(roots: anchors, exclusions: exclusions, recognizedRoots: recognized)
    }

    // Recognition-limited public metadata policy. Locality does not prove universal provider
    // absence or guarantee no hydration. Separate path checks and xattr calls are not a CAS.
    private func admit(_ url: URL, in scope: TagMutationScope) async throws {
        guard url.isFileURL, url == url.standardizedFileURL else { throw TagMutationFailure.outsideScope }
        let recognized = try await resolvedRecognizedRoots() + scope.recognizedRoots
        if recognized.contains(where: { TagMetadataReadPolicy.contains(url, in: $0) }) ||
            scope.exclusions.contains(where: { TagMetadataReadPolicy.contains(url, in: $0.logical) }) {
            throw TagMutationFailure.excluded
        }
        guard scope.roots.contains(where: { TagMetadataReadPolicy.contains(url, in: $0.logical) }) else {
            throw TagMutationFailure.outsideScope
        }
        let values = try await policy.location(url)
        if values.isSymbolicLink == true { throw TagMutationFailure.symbolicLink }
        guard values.isLocalVolume == true, values.isUbiquitous == false,
              values.isSymbolicLink == false, values.isDirectory != nil else {
            throw TagMutationFailure.unavailableMetadata
        }
        let physical = try await policy.physicalURL(url)
        if recognized.contains(where: { TagMetadataReadPolicy.contains(physical, in: $0) }) ||
            scope.exclusions.contains(where: { TagMetadataReadPolicy.contains(physical, in: $0.physical) ||
                TagMetadataReadPolicy.contains(physical, in: $0.logical) }) {
            throw TagMutationFailure.excluded
        }
        guard scope.roots.contains(where: {
            TagMetadataReadPolicy.contains(url, in: $0.logical) && TagMetadataReadPolicy.contains(physical, in: $0.physical)
        }) else { throw TagMutationFailure.outsideScope }
    }

    private func agreement(_ url: URL, fd: Int32, identity: FileTags.Identity? = nil) throws -> FileTags.Identity {
        let descriptor = try io.status(fd)
        let path = try io.pathStatus(url)
        try descriptor.validate()
        try path.validate()
        guard descriptor.identity == path.identity, identity == nil || identity == descriptor.identity else {
            throw TagMutationFailure.changedIdentity
        }
        return descriptor.identity
    }

    public func snapshot(_ url: URL, in scope: TagMutationScope) async throws -> FileTags.Snapshot {
        try Task.checkCancellation()
        let logical = url.standardizedFileURL
        try await admit(logical, in: scope)
        try Task.checkCancellation()
        let fd = try io.open(logical)
        defer { io.close(fd) }
        let identity = try agreement(logical, fd: fd)
        let raw = try io.read(fd)
        let tags = try raw.tags
        try await admit(logical, in: scope)
        _ = try agreement(logical, fd: fd, identity: identity)
        return FileTags.Snapshot(logicalURL: logical, identity: identity, raw: raw, tags: tags)
    }

    public func apply(_ change: TagChange, in scope: TagMutationScope,
                      isCancelled: @Sendable () -> Bool = { false }) async -> TagMutationResult {
        do {
            let desired = FileTags.RawAttribute.present(try change.exactReplacement ?? FileTags.encode(change.replacement))
            guard case .present(let data) = desired, data.count <= TagMutationIO.maximumBytes else {
                throw TagMutationFailure.oversizedAttribute
            }
            return await mutate(change.snapshot, to: desired, in: scope, isCancelled: isCancelled)
        } catch {
            return TagMutationResult(outcome: .failedBeforeWrite, receipt: nil, message: String(describing: error))
        }
    }

    public func restore(_ receipt: TagMutationReceipt,
                        isCancelled: @Sendable () -> Bool = { false }) async -> TagMutationResult {
        guard receipt.verified else {
            return TagMutationResult(outcome: .rejectedConflict, receipt: nil, message: "Unverified receipt requires inspection.")
        }
        do {
            let expected = FileTags.Snapshot(logicalURL: receipt.snapshot.logicalURL, identity: receipt.snapshot.identity,
                raw: receipt.expectedPoststate, tags: try receipt.expectedPoststate.tags)
            return await mutate(expected, to: receipt.snapshot.raw, in: receipt.scope, isCancelled: isCancelled)
        } catch {
            return TagMutationResult(outcome: .failedBeforeWrite, receipt: nil, message: String(describing: error))
        }
    }

    private func mutate(_ snapshot: FileTags.Snapshot, to desired: FileTags.RawAttribute,
                        in scope: TagMutationScope, isCancelled: @Sendable () -> Bool) async -> TagMutationResult {
        var issued: TagMutationReceipt?
        do {
            if Task.isCancelled || isCancelled() { throw CancellationError() }
            try await admit(snapshot.logicalURL, in: scope)
            if Task.isCancelled || isCancelled() { throw CancellationError() }
            let fd = try io.open(snapshot.logicalURL)
            defer { io.close(fd) }
            _ = try agreement(snapshot.logicalURL, fd: fd, identity: snapshot.identity)
            guard try io.read(fd) == snapshot.raw else { throw TagMutationFailure.changedAttribute }
            if snapshot.raw == desired { return TagMutationResult(outcome: .unchanged, receipt: nil, message: nil) }
            try await admit(snapshot.logicalURL, in: scope)
            _ = try agreement(snapshot.logicalURL, fd: fd, identity: snapshot.identity)
            guard try io.read(fd) == snapshot.raw else { throw TagMutationFailure.changedAttribute }
            if Task.isCancelled || isCancelled() { throw CancellationError() }
            // CREATE/REPLACE guard existence only. Concurrent writers/link creation can race us.
            try io.write(fd, snapshot.raw, desired)
            issued = TagMutationReceipt(snapshot: snapshot, scope: scope, expectedPoststate: desired, verified: false)
            // Finish verification even if cancellation arrives during the synchronous syscall.
            guard try io.read(fd) == desired else { throw TagMutationFailure.changedAttribute }
            _ = try agreement(snapshot.logicalURL, fd: fd, identity: snapshot.identity)
            issued = TagMutationReceipt(snapshot: snapshot, scope: scope, expectedPoststate: desired, verified: true)
            return TagMutationResult(outcome: .changed, receipt: issued, message: nil)
        } catch {
            let outcome: TagMutationOutcome
            if issued != nil { outcome = .writeSucceededUnverified }
            else if error is CancellationError { outcome = .cancelledBeforeWrite }
            else if error is TagMutationFailure { outcome = .rejectedConflict }
            else { outcome = .failedBeforeWrite }
            return TagMutationResult(outcome: outcome, receipt: issued, message: String(describing: error))
        }
    }
}
