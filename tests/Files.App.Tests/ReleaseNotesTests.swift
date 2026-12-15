// Licensed under the MIT License.

import Testing
@testable import FilesApp

@MainActor
struct ReleaseNotesTests {
    @Test func updateCheckSelectsHighestPublishedStableVersion() {
        let releases = [
            release("v1.9.9"),
            release("v9.0.0", draft: true),
            release("v5.0.0-beta.1", prerelease: true),
            release("archive"),
            release("v1.10.0")
        ]

        #expect(ReleaseNotesViewModel.latestUpdate(in: releases, installedVersion: "1.9.8")?.tagName == "v1.10.0")
        #expect(ReleaseNotesViewModel.latestUpdate(in: releases, installedVersion: "1.10.0") == nil)
        #expect(ReleaseNotesViewModel.latestUpdate(in: [], installedVersion: "1.0.0") == nil)
    }

    private func release(_ tag: String, draft: Bool = false, prerelease: Bool = false) -> ReleaseNotesViewModel.Release {
        .init(name: nil, tagName: tag, body: nil, draft: draft, prerelease: prerelease)
    }
}
