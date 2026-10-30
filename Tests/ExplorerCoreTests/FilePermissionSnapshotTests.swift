import Darwin
import Foundation
import Testing
@testable import ExplorerCore

private struct PermissionFixture {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("FilePermissions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    }

    func item(_ name: String, directory: Bool = false, mode: Int = 0o600) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: directory)
        if directory {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        } else {
            try #require(FileManager.default.createFile(atPath: url.path, contents: nil))
        }
        try #require(chmod(url.path, mode_t(mode)) == 0)
        return url
    }

    func cleanup() {
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }
}

private func permissionMetadata(_ url: URL) throws -> stat {
    var metadata = stat()
    guard lstat(url.path, &metadata) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    return metadata
}

private func permissionACLText(_ url: URL) throws -> String {
    guard let acl = acl_get_file(url.path, ACL_TYPE_EXTENDED) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    guard let text = acl_to_text(acl, nil) else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { acl_free(text) }
    return String(cString: text)
}

struct FilePermissionSnapshotTests {
    @Test(arguments: [false, true])
    func unchangedOwnedItemAppliesAndReturnsBoundStateForRepeatedApply(directory: Bool) throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let initialMode = directory ? 0o700 : 0o600
        let url = try fixture.item("item", directory: directory, mode: initialMode)
        let metadata = try permissionMetadata(url)
        let original = try FilePermissionSnapshot(url: url)
        #expect(original.device == metadata.st_dev && original.inode == metadata.st_ino)
        #expect(original.fileType == metadata.st_mode & mode_t(S_IFMT))
        #expect(original.ownerID == getuid() && original.ownerID == metadata.st_uid)
        #expect(original.groupID == metadata.st_gid && original.mode == initialMode)

        let firstMode = directory ? 0o750 : 0o640
        let updated = try original.applying(mode: firstMode)
        let committed = try permissionMetadata(url)
        #expect(Int(committed.st_mode & 0o7777) == firstMode)
        #expect(updated.mode == Int(committed.st_mode & 0o7777))
        #expect(updated.inode == original.inode && updated.device == original.device)
        #expect(updated.fileType == original.fileType && updated.ownerID == original.ownerID && updated.groupID == original.groupID)
        #expect(original.mode == initialMode)
        #expect(throws: FilePermissionSnapshot.Failure.changedSinceSnapshot) { try original.applying(mode: initialMode) }

        let repeated = try updated.applying(mode: initialMode)
        #expect(repeated == original)
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == initialMode)
    }

    @Test func sameModeReplacementIsRefusedWithoutChangingEitherInode() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let url = try fixture.item("item")
        let original = try FilePermissionSnapshot(url: url)
        let aside = fixture.root.appendingPathComponent("original")
        // Retaining the old inode makes this independent of inode reuse by the fixture filesystem.
        try FileManager.default.moveItem(at: url, to: aside)
        _ = try fixture.item("item")
        let replacement = try permissionMetadata(url)
        try #require(replacement.st_ino != original.inode)
        try #require(Int(replacement.st_mode & 0o7777) == original.mode)

        #expect(throws: FilePermissionSnapshot.Failure.changedSinceSnapshot) { try original.applying(mode: 0o640) }
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == 0o600)
        #expect(Int(try permissionMetadata(aside).st_mode & 0o7777) == 0o600)
    }

    @Test func initialAndReplacementSymlinksLeaveTheTargetUntouched() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let target = try fixture.item("target", mode: 0o640)
        let link = fixture.root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        #expect(throws: FilePermissionSnapshot.Failure.symbolicLink) { try FilePermissionSnapshot(url: link) }

        let url = try fixture.item("item")
        let original = try FilePermissionSnapshot(url: url)
        let aside = fixture.root.appendingPathComponent("original")
        try FileManager.default.moveItem(at: url, to: aside)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
        #expect(throws: POSIXError(.ELOOP)) { try original.applying(mode: 0o644) }
        #expect(Int(try permissionMetadata(target).st_mode & 0o7777) == 0o640)
        #expect(Int(try permissionMetadata(aside).st_mode & 0o7777) == 0o600)
        #expect(try permissionMetadata(url).st_mode & mode_t(S_IFMT) == mode_t(S_IFLNK))
    }

    @Test func staleModeAndFileTypeAreRefused() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let url = try fixture.item("item", mode: 0o700)
        let original = try FilePermissionSnapshot(url: url)
        try #require(chmod(url.path, 0o740) == 0)
        #expect(throws: FilePermissionSnapshot.Failure.changedSinceSnapshot) { try original.applying(mode: 0o750) }
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == 0o740)

        try #require(chmod(url.path, 0o700) == 0)
        try FileManager.default.moveItem(at: url, to: fixture.root.appendingPathComponent("original"))
        _ = try fixture.item("item", directory: true, mode: 0o700)
        #expect(throws: FilePermissionSnapshot.Failure.changedSinceSnapshot) { try original.applying(mode: 0o750) }
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == 0o700)
    }

    @Test func onlyLowPermissionBitsCanBeRequestedAndSpecialBitsAreRetained() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let url = try fixture.item("folder", directory: true, mode: 0o3700)
        let original = try FilePermissionSnapshot(url: url)
        try #require(original.mode == 0o3700)
        for invalid in [-1, 0o1000, 0o4640] {
            #expect(throws: FilePermissionSnapshot.Failure.invalidMode) { try original.applying(mode: invalid) }
        }
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == 0o3700)
        let updated = try original.applying(mode: 0o750)
        #expect(updated.mode == 0o3750)
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == 0o3750)
    }

    @Test func modeApplyPreservesAnExistingExtendedACLWhenSupported() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let url = try fixture.item("item")
        var acl = acl_init(1)
        try #require(acl != nil)
        defer { if let acl { acl_free(UnsafeMutableRawPointer(acl)) } }
        var entry: acl_entry_t?
        try #require(acl_create_entry(&acl, &entry) == 0)
        let ace = try #require(entry)
        try #require(acl_set_tag_type(ace, ACL_EXTENDED_ALLOW) == 0)
        var principal = UUID().uuid
        try #require(withUnsafePointer(to: &principal) { acl_set_qualifier(ace, $0) } == 0)
        var permissions: acl_permset_t?
        try #require(acl_get_permset(ace, &permissions) == 0)
        let bits = try #require(permissions)
        try #require(acl_clear_perms(bits) == 0)
        try #require(acl_add_perm(bits, ACL_READ_ATTRIBUTES) == 0)
        try #require(acl_add_perm(bits, ACL_READ_SECURITY) == 0)
        if acl_set_file(url.path, ACL_TYPE_EXTENDED, acl) != 0 {
            let error = POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            guard error.code == .ENOTSUP else { throw error }
            withKnownIssue("The disposable fixture volume does not support extended ACLs.") { Issue.record(error) }
            return
        }
        let before = try permissionACLText(url)
        let original = try FilePermissionSnapshot(url: url)
        let updated = try original.applying(mode: 0o640)
        #expect(updated.mode & 0o777 == 0o640)
        #expect(try permissionACLText(url) == before)
    }

    @Test func inaccessibleOwnedZeroModeReportsDenialAndCanBeCleanedUp() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        let url = try fixture.item("item", mode: 0)
        // Cleanup alone uses pathname chmod on this private fixture, never the production apply path.
        defer { #expect(chmod(url.path, 0o600) == 0) }
        try #require(geteuid() != 0)
        let original = try FilePermissionSnapshot(url: url)
        #expect(original.mode == 0 && original.ownerID == getuid())
        #expect(throws: POSIXError(.EACCES)) { try original.applying(mode: 0o600) }
        #expect(Int(try permissionMetadata(url).st_mode & 0o7777) == 0)
    }

    @Test func rejectsNonlocalURLsMissingItemsAndUnsupportedTypes() throws {
        let fixture = try PermissionFixture(); defer { fixture.cleanup() }
        for address in ["https://example.com/item", "file://remote/tmp/item", "file:///tmp/item%00suffix"] {
            let url = try #require(URL(string: address))
            #expect(throws: ExplorerError.self) { try FilePermissionSnapshot(url: url) }
        }
        let literalPercent = try fixture.item("literal%00suffix")
        #expect(try FilePermissionSnapshot(url: literalPercent).inode == permissionMetadata(literalPercent).st_ino)
        let missing = fixture.root.appendingPathComponent("missing")
        #expect(throws: POSIXError(.ENOENT)) { try FilePermissionSnapshot(url: missing) }
        let pipe = fixture.root.appendingPathComponent("pipe")
        try #require(mkfifo(pipe.path, 0o600) == 0)
        #expect(throws: FilePermissionSnapshot.Failure.unsupportedFileType) { try FilePermissionSnapshot(url: pipe) }
    }
}
