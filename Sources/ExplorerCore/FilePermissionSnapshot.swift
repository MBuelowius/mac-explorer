import Darwin
import Foundation

public struct FilePermissionSnapshot: Equatable, Sendable {
    public enum Failure: LocalizedError, Equatable, Sendable {
        case symbolicLink, unsupportedFileType, invalidMode, changedSinceSnapshot
        case verificationFailed(Int32), changedDuringVerification

        public var errorDescription: String? {
            switch self {
            case .symbolicLink: "Symbolic link permissions cannot be edited here."
            case .unsupportedFileType: "Permissions can only be edited for regular files and folders."
            case .invalidMode: "Only read, write and execute bits (000–777) can be requested."
            case .changedSinceSnapshot: "The item or its permissions changed since they were displayed. Reopen Properties before applying permissions."
            case .verificationFailed(let code):
                "Permissions were applied, but could not be verified: \(POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO).localizedDescription) Reopen Properties to check the current permissions."
            case .changedDuringVerification:
                "The permission change could not be confirmed. Reopen Properties to check the current permissions."
            }
        }
    }

    public let url: URL
    public let device: dev_t
    public let inode: ino_t
    public let fileType: mode_t
    public let mode: Int
    public let ownerID: uid_t
    public let groupID: gid_t

    public init(url: URL) throws {
        guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
              url.path.hasPrefix("/"), !url.path(percentEncoded: false).contains("\0") else { throw ExplorerError.invalidAddress }
        var metadata = stat()
        guard lstat(url.path, &metadata) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try self.init(url: url, metadata: metadata)
    }

    private init(url: URL, metadata: stat) throws {
        let type = metadata.st_mode & mode_t(S_IFMT)
        guard type != mode_t(S_IFLNK) else { throw Failure.symbolicLink }
        guard type == mode_t(S_IFREG) || type == mode_t(S_IFDIR) else { throw Failure.unsupportedFileType }
        self.url = url
        device = metadata.st_dev
        inode = metadata.st_ino
        fileType = type
        mode = Int(metadata.st_mode & 0o7777)
        ownerID = metadata.st_uid
        groupID = metadata.st_gid
    }

    public func applying(mode requestedMode: Int) throws -> FilePermissionSnapshot {
        guard (0...0o777).contains(requestedMode) else { throw Failure.invalidMode }
        let updatedMode = mode_t((mode & 0o7000) | requestedMode)
        // Event-only descriptors avoid requesting file data access; open can still be denied.
        let descriptor = open(url.path, O_EVTONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }

        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        // Compare with the displayed state, not metadata reread from the pathname at Apply time.
        guard try FilePermissionSnapshot(url: url, metadata: metadata) == self else { throw Failure.changedSinceSnapshot }
        guard fchmod(descriptor, updatedMode) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

        guard fstat(descriptor, &metadata) == 0 else { throw Failure.verificationFailed(errno) }
        let updated = try FilePermissionSnapshot(url: url, metadata: metadata)
        guard updated.device == device, updated.inode == inode, updated.fileType == fileType,
              updated.ownerID == ownerID, updated.groupID == groupID,
              updated.mode & 0o777 == requestedMode else { throw Failure.changedDuringVerification }
        return updated
    }
}
