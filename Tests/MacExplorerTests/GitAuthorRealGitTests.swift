import AppKit
import Foundation
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private struct AuthorRepositoryFixture {
    let root: URL

    init(root: URL) throws {
        self.root = root
        _ = try git(["init", "--initial-branch=main", "--template="])
    }

    func commit(_ name: String, author: String) throws {
        try Data("Owned author fixture: \(name)".utf8).write(to: root.appendingPathComponent(name))
        _ = try git(["add", "--", name])
        _ = try git(["commit", "--no-gpg-sign", "-m", name], author: author)
    }

    @discardableResult
    func git(_ arguments: [String], author: String = "Fixture author") throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
            "-c", "commit.gpgSign=false", "-c", "user.name=Fixture committer", "-c", "user.email=fixture@example.invalid",
            "-C", root.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "GIT_AUTHOR_NAME": author,
            "GIT_AUTHOR_EMAIL": "fixture@example.invalid"]
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw NSError(domain: "AuthorFixtureGit", code: Int(process.terminationStatus),
                userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)])
        }
        return String(decoding: data, as: UTF8.self)
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct GitAuthorRealGitTests {
    private func settle(_ browser: FileBrowser) async {
        browser.view.window?.contentView?.layoutSubtreeIfNeeded()
        browser.view.layoutSubtreeIfNeeded()
        browser.table.layoutSubtreeIfNeeded()
        browser.updateAuthorViewport()
        if let task = browser.gitAuthorDetails.task { await task.value }
    }

    private func assertAuthor(_ author: String, name: String, browser: FileBrowser) throws {
        let row = try #require(browser.entries.firstIndex { $0.name == name })
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "gitAuthorDetails" })
        #expect(!browser.table.tableColumns[column].isHidden)
        let cell = try #require(browser.table.view(atColumn: column, row: row, makeIfNecessary: true) as? FileCell)
        #expect(cell.textField?.stringValue == author)
        #expect(browser.gitAuthorDetails.cell(for: browser.entries[row].url).text == author)
    }

    @Test func actualGitAuthorsRemainPerItemAndIndependentInBothPanes() async throws {
        try await withDetailsWidthFixture { fixture in
            let primary = try AuthorRepositoryFixture(root: fixture.folder("Primary"))
            try primary.commit("alpha.txt", author: "Alice Original")
            try primary.commit("beta.txt", author: "Bob Later")
            try primary.commit("noise.txt", author: "Carol HEAD")
            try Data("Untracked owned fixture".utf8).write(to: primary.root.appendingPathComponent("untracked.txt"))
            #expect(try primary.git(["log", "-1", "--format=%an"]) == "Carol HEAD\n")
            let secondary = try AuthorRepositoryFixture(root: fixture.folder("Companion"))
            try secondary.commit("gamma.txt", author: "David Companion")
            fixture.defaults.set(true, forKey: "column.gitAuthorDetails")
            UserDefaults.standard.set(true, forKey: "column.gitAuthorDetails")
            let controller = fixture.window()
            controller.showWindow(nil)
            controller.navigate(primary.root)
            if let listing = controller.listingTask { await listing.value }
            await settle(controller.browser)
            controller.browser.select(urls: [primary.root.appendingPathComponent("alpha.txt")])
            let primarySelection = controller.browser.selected.map(\.url)
            let primaryHistory = controller.history
            try assertAuthor("Alice Original", name: "alpha.txt", browser: controller.browser)
            try assertAuthor("Bob Later", name: "beta.txt", browser: controller.browser)
            try assertAuthor("Carol HEAD", name: "noise.txt", browser: controller.browser)
            try assertAuthor("", name: "untracked.txt", browser: controller.browser)
            #expect(controller.browser.gitAuthorDetails.cell(for: primary.root.appendingPathComponent("untracked.txt")).tooltip == "No commit found")
            controller.toggleDualPane(nil)
            let pane = try #require(controller.companion)
            pane.navigate(secondary.root)
            if let listing = pane.task { await listing.value }
            await settle(pane.browser)
            await settle(controller.browser)
            try assertAuthor("David Companion", name: "gamma.txt", browser: pane.browser)
            try assertAuthor("Alice Original", name: "alpha.txt", browser: controller.browser)
            #expect(controller.browser.gitAuthorDetails !== pane.browser.gitAuthorDetails)
            #expect(controller.browser.selected.map(\.url) == primarySelection)
            #expect(controller.history == primaryHistory)
            #expect(pane.browser.entries.map(\.name) == ["gamma.txt"])
        }
    }
}
}
