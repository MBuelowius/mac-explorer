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

    @discardableResult
    func commit(_ name: String, author: String, date: String = "2001-01-01T00:00:00+00:00",
                subject: String? = nil, body: String? = nil) throws -> String {
        try Data("Owned author fixture: \(name)".utf8).write(to: root.appendingPathComponent(name))
        _ = try git(["add", "--", name])
        var arguments = ["commit", "--no-gpg-sign", "-m", subject ?? name]
        if let body { arguments += ["-m", body] }
        _ = try git(arguments, author: author, authorDate: date)
        return try git(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @discardableResult
    func git(_ arguments: [String], author: String = "Fixture author", authorDate: String = "2001-01-01T00:00:00+00:00") throws -> String {
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null",
            "-c", "commit.gpgSign=false", "-c", "user.name=Fixture committer", "-c", "user.email=fixture@example.invalid",
            "-C", root.path] + arguments
        process.environment = ["PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_NOSYSTEM": "1",
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_TERMINAL_PROMPT": "0", "GIT_AUTHOR_NAME": author,
            "GIT_AUTHOR_EMAIL": "fixture@example.invalid", "GIT_AUTHOR_DATE": authorDate,
            "GIT_COMMITTER_DATE": "2020-12-31T00:00:00+00:00"]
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
        browser.updateCommitViewport()
        if let task = browser.gitCommitDetails.task { await task.value }
    }

    private func assertAuthor(_ author: String, name: String, browser: FileBrowser) throws {
        let row = try #require(browser.entries.firstIndex { $0.name == name })
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "gitAuthorDetails" })
        #expect(!browser.table.tableColumns[column].isHidden)
        let cell = try #require(browser.table.view(atColumn: column, row: row, makeIfNecessary: true) as? FileCell)
        #expect(cell.textField?.stringValue == author)
        #expect(browser.gitCommitDetails.cell(for: browser.entries[row].url).text == author)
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
            #expect(controller.browser.gitCommitDetails.cell(for: primary.root.appendingPathComponent("untracked.txt")).tooltip == "No commit found")
            controller.toggleDualPane(nil)
            let pane = try #require(controller.companion)
            pane.navigate(secondary.root)
            if let listing = pane.task { await listing.value }
            await settle(pane.browser)
            await settle(controller.browser)
            try assertAuthor("David Companion", name: "gamma.txt", browser: pane.browser)
            try assertAuthor("Alice Original", name: "alpha.txt", browser: controller.browser)
            #expect(controller.browser.gitCommitDetails !== pane.browser.gitCommitDetails)
            #expect(controller.browser.selected.map(\.url) == primarySelection)
            #expect(controller.history == primaryHistory)
            #expect(pane.browser.entries.map(\.name) == ["gamma.txt"])
        }
    }
}
}

private actor CommitFieldReadProbe {
    private(set) var reads: [[URL]] = []
    func record(_ urls: [URL]) { reads.append(urls) }
}

extension AppKitWindowTests.GitAuthorRealGitTests {
    private func assertCommitCell(_ expected: String, name: String, columnID: DetailsSizingColumn,
                                  tooltip: String? = nil, browser: FileBrowser) throws {
        let row = try #require(browser.entries.firstIndex { $0.name == name })
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == columnID.rawValue })
        #expect(!browser.table.tableColumns[column].isHidden)
        let cell = try #require(browser.table.view(atColumn: column, row: row, makeIfNecessary: true) as? FileCell)
        #expect(cell.textField?.stringValue == expected)
        #expect(browser.detailsPresentation().text(browser.entries[row], column: columnID) == expected)
        if let tooltip { #expect(cell.toolTip == tooltip) }
    }

    @Test func actualGitFieldsShareReadsAndKeepAuthorDateSubjectAndFullSHA() async throws {
        try await withDetailsWidthFixture { fixture in
            let primary = try AuthorRepositoryFixture(root: fixture.folder("PrimaryFields"))
            let alphaDate = "2001-02-03T04:05:06+05:30"
            let alphaSubject = "Alpha subject – Prüfung 日本語"
            let alpha = try primary.commit("alpha.txt", author: "Alice Original", date: alphaDate,
                                           subject: alphaSubject, body: "BODY-MUST-STAY-HIDDEN")
            let beta = try primary.commit("beta.txt", author: "Bob Later", date: "2010-06-07T08:09:10+00:00", subject: "Beta subject")
            try primary.commit("noise.txt", author: "Carol HEAD", date: "2020-01-01T00:00:00+00:00", subject: "HEAD subject")
            try Data("Untracked owned fixture".utf8).write(to: primary.root.appendingPathComponent("untracked.txt"))
            let secondary = try AuthorRepositoryFixture(root: fixture.folder("CompanionFields"))
            let gamma = try secondary.commit("gamma.txt", author: "David Companion", date: "2015-08-09T10:11:12+00:00", subject: "Independent subject")
            fixture.defaults.set(true, forKey: "column.gitAuthorDetails")
            UserDefaults.standard.set(true, forKey: "column.gitAuthorDetails")
            var probes: [CommitFieldReadProbe] = []
            let factory: GitCommitDetails.Factory = {
                let probe = CommitFieldReadProbe(), repository = GitRepository()
                probes.append(probe)
                return GitCommitDetails(reader: { folder, items, policy in
                    await probe.record(items)
                    return try await repository.itemHistory(in: folder, items: items, commitLimit: 128, cachePolicy: policy)
                }, debounce: {})
            }
            let controller = fixture.window(commitFactory: factory)
            controller.showWindow(nil)
            controller.navigate(primary.root)
            if let listing = controller.listingTask { await listing.value }
            await settle(controller.browser)
            #expect(probes.count == 1)
            let initial = await probes[0].reads
            #expect(initial.count == 1)
            let ids: [DetailsColumn] = [.gitDateDetails, .gitMessageDetails, .gitSHADetails]
            controller.browser.select(urls: [primary.root.appendingPathComponent("beta.txt")])
            let selection = controller.browser.selected.map(\.url), history = controller.history
            for id in ids { controller.browser.editDetailsColumn(id, visible: true) }
            await settle(controller.browser)
            let afterEnable = await probes[0].reads
            #expect(afterEnable.count == 1)
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            formatter.doesRelativeDateFormatting = true
            let expectedDate = formatter.string(from: try #require(ISO8601DateFormatter().date(from: alphaDate)))
            try assertCommitCell(expectedDate, name: "alpha.txt", columnID: .gitDateDetails, browser: controller.browser)
            try assertCommitCell(alphaSubject, name: "alpha.txt", columnID: .gitMessageDetails, tooltip: alphaSubject, browser: controller.browser)
            try assertCommitCell(String(alpha.prefix(7)), name: "alpha.txt", columnID: .gitSHADetails, tooltip: alpha, browser: controller.browser)
            try assertCommitCell("Beta subject", name: "beta.txt", columnID: .gitMessageDetails, browser: controller.browser)
            try assertCommitCell(String(beta.prefix(7)), name: "beta.txt", columnID: .gitSHADetails, tooltip: beta, browser: controller.browser)
            for id in [DetailsSizingColumn.gitDateDetails, .gitMessageDetails, .gitSHADetails] {
                try assertCommitCell("", name: "untracked.txt", columnID: id, tooltip: "No commit found", browser: controller.browser)
            }
            controller.browser.editDetailsColumn(.gitAuthorDetails, visible: false)
            for _ in 0..<3 { await settle(controller.browser) }
            var fitted: [String: CGFloat] = [:]
            await controller.browser.fitDetailsColumns(columns: [.gitDateDetails, .gitMessageDetails, .gitSHADetails],
                context: DetailsWidthEditContext(isCurrent: { true }, save: { fitted = $0 }), yield: {})
            #expect(Set(fitted.keys) == Set(["gitDateDetails", "gitMessageDetails", "gitSHADetails"]))
            let afterFit = await probes[0].reads
            #expect(afterFit.count == 1)
            controller.openCompanion(.folder(secondary.root))
            let pane = try #require(controller.companion)
            if let listing = pane.task { await listing.value }
            await settle(pane.browser)
            #expect(probes.count == 2)
            for id in ids { pane.browser.editDetailsColumn(id, visible: true) }
            await settle(pane.browser)
            try assertCommitCell("Independent subject", name: "gamma.txt", columnID: .gitMessageDetails, browser: pane.browser)
            try assertCommitCell(String(gamma.prefix(7)), name: "gamma.txt", columnID: .gitSHADetails, tooltip: gamma, browser: pane.browser)
            let companionReads = await probes[1].reads
            let finalPrimaryReads = await probes[0].reads
            #expect(companionReads.count == 1)
            #expect(finalPrimaryReads.count == 1)
            #expect(controller.browser.selected.map(\.url) == selection)
            #expect(controller.history == history)
            #expect(controller.browser.table.tableColumns.last?.identifier.rawValue == "path")
        }
    }
}
