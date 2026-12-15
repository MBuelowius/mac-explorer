// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct AddItemServiceTests {
    @Test func templateFilesBecomeEntriesNamedAfterTheFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: "mx-templates-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let service = AddItemService(directory: directory)
        await service.initializeAsync()
        try Data("x".utf8).write(to: directory.appending(component: "Report.docx"))
        try Data().write(to: directory.appending(component: "Makefile"))
        try FileManager.default.createDirectory(at: directory.appending(component: "folder"), withIntermediateDirectories: false)
        let entries = try #require(service.getEntries())
        #expect(entries.map(\.name) == ["Makefile", "Report"])
        #expect(entries.map(\.extension) == ["", ".docx"])
        #expect(entries[1].template.map { URL(fileURLWithPath: $0).lastPathComponent } == "Report.docx")
    }
}

struct ConnectToServerTests {
    @Test func serverAddressNeedsAFileSharingSchemeAndHost() {
        #expect(WindowsDialogService.serverURL("smb://host/share") != nil)
        #expect(WindowsDialogService.serverURL("afp://host") != nil)
        #expect(WindowsDialogService.serverURL("http://host") == nil)
        #expect(WindowsDialogService.serverURL("smb://") == nil)
    }
}
