// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct PropertiesTests {
    private func pages(_ item: Any) -> [PropertiesNavigationViewItemType] {
        PropertiesNavigationItemsFactory.initialize(item).map(\.itemType)
    }

    private func item(_ path: String? = nil, folder: Bool = false) -> ListedItem {
        let item = ListedItem()
        item.itemPath = path
        item.primaryItemAttribute = folder ? .folder : .file
        return item
    }

    @Test func navigationPagesFollowTheSelection() {
        #expect(pages(item("/tmp/a.txt")) == [.general, .security, .hashes, .details, .customization])
        #expect(pages(item("/tmp/folder", folder: true)) == [.general, .security, .customization])
        #expect(pages([item("/tmp/a.txt"), item("/tmp/b.txt")]) == [.general, .details])
        #expect(pages([item("/tmp/a.txt"), item("/tmp/folder", folder: true)]) == [.general])
        let package = item("/tmp/App.app", folder: true)
        package.isPackage = true
        #expect(pages(package).contains(.signatures))
    }

    @Test func commandIIsBoundToAnAvailablePropertiesCommand() {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let commands = ioc.getRequiredService(ICommandManager.self)
        #expect(commands[HotKey(.i, .ctrl)].code == .openProperties)
        #expect((commands[.openProperties] as? ActionCommand)?.isServiceAvailable == true)
    }

    @Test func combinedAttributeIsMixedWhenItemsDiffer() {
        #expect(CombinedProperties.combinedState([true, true]) == true)
        #expect(CombinedProperties.combinedState([false, false]) == false)
        #expect(CombinedProperties.combinedState([true, false]) == nil)
    }

    @Test func folderSizeCountsFilesAndSkipsSymlinks() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "sub"), withIntermediateDirectories: true)
        try Data(count: 100).write(to: root.appending(path: "a.bin"))
        try Data(count: 50).write(to: root.appending(path: "sub/b.bin"))
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: root.appending(path: "a.bin"))

        let size = await BaseProperties.calculateFolderSize(root)
        #expect(size.size == 150)
        #expect(size.filesCount == 2)
        #expect(size.foldersCount == 1)
        #expect(size.sizeOnDisk >= size.size)
    }

    @Test func hashInputMatchesACalculatedAlgorithmIgnoringCase() async throws {
        let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("abc".utf8).write(to: file)
        #expect(try await HashesViewModel.calculateHash("MD5", file.path) == "900150983cd24fb0d6963f7d28e17f72")

        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = host.getRequiredService(IUserSettingsService.self)
        let viewModel = HashesViewModel(item(file.path), userSettingsService: settings)
        viewModel.hashes[1].hashValue = "900150983cd24fb0d6963f7d28e17f72"
        #expect(viewModel.findMatchingAlgorithm("900150983CD24FB0D6963F7D28E17F72") == "MD5")
        #expect(viewModel.findMatchingAlgorithm("0000") == "")
        #expect(viewModel.findMatchingAlgorithm(nil) == "")
        viewModel.dispose()

        viewModel.toggleIsEnabled("SHA512")
        #expect(settings.generalSettingsService.showHashesDictionary?["SHA512"] == true)
        #expect(settings.generalSettingsService.showHashesDictionary?["MD5"] == true)
        viewModel.dispose()
    }

    @Test func extendedAclEntriesRoundTripAndPosixEntriesFollow() throws {
        let file = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data().write(to: file)
        chmod(file.path, 0o640)
        let service = StorageSecurityService()
        let everyone = try #require(AccessControlPrincipal(gid: 12).sid)

        #expect(service.addAce(file.path, false, everyone) == 0)
        let (error, acl) = service.getAcl(file.path, false)
        #expect(error == 0 && acl.isValid)
        #expect(acl.accessControlEntries.map(\.posixClass) == [nil, .owner, .group, .everyone])
        let added = acl.accessControlEntries[0]
        #expect(added.principal.sid == everyone && added.accessControlType == .allow)
        #expect(added.accessMaskFlags == .readAndExecute)
        #expect(acl.accessControlEntries[1].accessMaskFlags == AccessMaskFlags(posix: 6))
        #expect(acl.accessControlEntries[3].accessMaskFlags == .null)

        #expect(service.setPosixPermissions(file.path, .everyone, 4) == 0)
        #expect(service.deleteAce(file.path, 0) == 0)
        let after = service.getAcl(file.path, false).acl.accessControlEntries
        #expect(after.map(\.posixClass) == [.owner, .group, .everyone])
        #expect(after[2].accessMaskFlags == .read)
    }

    @Test func advancedPermissionNamesFitFilesAndFolders() {
        let entry = AccessControlEntry.getDefault(true, "")
        let folder = SecurityAdvancedAccessControlItemFactory.initialize(entry, true, true).map(\.accessMaskName)
        let file = SecurityAdvancedAccessControlItemFactory.initialize(entry, true, false).map(\.accessMaskName)
        #expect(folder.contains("SecurityTraverseLabelText".getLocalizedResource()))
        #expect(!folder.contains("SecurityExecuteFileLabelText".getLocalizedResource()))
        #expect(file.contains("SecurityExecuteFileLabelText".getLocalizedResource()))
        #expect(entry.accessMaskFlagsHumanized == "SecurityReadAndExecuteLabel.Text".getLocalizedResource())
    }

    @Test func signedSystemBinaryReportsAVerifiedAppleChain() async {
        let signatures = await DigitalSignaturesUtil.loadItemSignatures("/bin/ls")
        #expect(signatures.count == 1)
        #expect(signatures.first?.verified == true)
        #expect(signatures.first?.signChain.last?.issuedTo.contains("Apple") == true)
        #expect(await DigitalSignaturesUtil.loadItemSignatures(FileManager.default.temporaryDirectory.path).isEmpty)
    }
}
