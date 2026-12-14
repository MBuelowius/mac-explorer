// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@Suite
@MainActor
struct OpenWithTests {
    private func app(_ path: String) -> URL { URL(fileURLWithPath: path) }
    private func identity(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    @Test
    func defaultComesFirstAndBundlesAreDeduplicated() {
        let edit = app("/Applications/TextEdit.app"), code = app("/Applications/Code.app")
        let result = ShellContextFlyoutFactory.openWithApplications(
            [[code, app("/System/Applications/TextEdit.app"), edit, app("/Applications/BBEdit.app"), app("/Volumes/X/Code.app")]],
            defaults: [edit], identity: identity, name: identity)
        #expect(result.default?.path == "/System/Applications/TextEdit.app")
        #expect(result.others.map(identity) == ["BBEdit", "Code"])
    }

    @Test
    func multipleItemsShareOnlyCommonApplications() {
        let edit = app("/Applications/TextEdit.app"), preview = app("/Applications/Preview.app"), code = app("/Applications/Code.app")
        let shared = ShellContextFlyoutFactory.openWithApplications(
            [[edit, code, preview], [code, edit]], defaults: [edit, edit], identity: identity, name: identity)
        #expect(shared.default == edit)
        #expect(shared.others == [code])

        let mixed = ShellContextFlyoutFactory.openWithApplications(
            [[edit, code], [code, edit]], defaults: [edit, code], identity: identity, name: identity)
        #expect(mixed.default == nil)
        #expect(mixed.others == [code, edit])
    }
}
