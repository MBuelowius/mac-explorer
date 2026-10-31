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
        if columnID == .git {
            #expect(cell.textField?.stringValue == "")
            #expect((cell.imageView?.image != nil) == !expected.isEmpty)
            #expect(cell.toolTip == (expected.isEmpty ? nil : expected))
            #expect(cell.accessibilityLabel() == (expected.isEmpty ? nil : expected))
            #expect(cell.accessibilityValue() as? String == (expected.isEmpty ? nil : expected))
        } else {
            #expect(cell.textField?.stringValue == expected)
            #expect(browser.detailsPresentation().text(browser.entries[row], column: columnID) == expected)
        }
        if let tooltip { #expect(cell.toolTip == tooltip) }
    }

    @Test func freshDefaultsShowActualGitFieldsInBothPanesWithSharedReads() async throws {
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
            for id in DetailsColumn.commitColumns {
                #expect(fixture.defaults.object(forKey: "column.\(id.rawValue)") == nil)
                #expect(UserDefaults.standard.object(forKey: "column.\(id.rawValue)") == nil)
            }
            controller.showWindow(nil)
            controller.navigate(primary.root)
            if let listing = controller.listingTask { await listing.value }
            await settle(controller.browser)
            #expect(probes.count == 1)
            let initial = await probes[0].reads
            #expect(initial.count == 1)
            let statusRepository = GitRepository()
            controller.browser.updateGit(try await statusRepository.inspect(primary.root))
            #expect(fixture.defaults.object(forKey: "column.git") == nil)
            #expect(UserDefaults.standard.object(forKey: "column.git") == nil)
            #expect(controller.browser.gitStatusColumnAvailable)
            try assertCommitCell("Untracked", name: "untracked.txt", columnID: .git, browser: controller.browser)
            try assertCommitCell("", name: "alpha.txt", columnID: .git, browser: controller.browser)
            controller.browser.select(urls: [primary.root.appendingPathComponent("beta.txt")])
            let selection = controller.browser.selected.map(\.url), history = controller.history
            for id in DetailsColumn.commitColumns {
                #expect(controller.browser.desiredDetailsColumns[id.rawValue] == true)
                let column = try #require(controller.browser.table.tableColumn(withIdentifier: .init(id.rawValue)))
                #expect(!column.isHidden)
                #expect(column.sortDescriptorPrototype == nil)
            }
            await settle(controller.browser)
            let afterEnable = await probes[0].reads
            #expect(afterEnable.count == 1)
            let formatter = controller.browser.detailsPresentation().dateFormatter
            let expectedDate = formatter.string(from: try #require(ISO8601DateFormatter().date(from: alphaDate)))
            try assertAuthor("Alice Original", name: "alpha.txt", browser: controller.browser)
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
            pane.browser.updateGit(try await statusRepository.inspect(secondary.root))
            #expect(pane.browser.gitStatusColumnAvailable)
            #expect(pane.browser.desiredDetailsColumns["git"] == true)
            try assertCommitCell("", name: "gamma.txt", columnID: .git, browser: pane.browser)
            #expect(probes.count == 2)
            for id in DetailsColumn.commitColumns {
                #expect(pane.browser.desiredDetailsColumns[id.rawValue] == true)
                let column = try #require(pane.browser.table.tableColumn(withIdentifier: .init(id.rawValue)))
                #expect(!column.isHidden)
                #expect(column.sortDescriptorPrototype == nil)
                #expect(fixture.defaults.object(forKey: "column.\(id.rawValue)") == nil)
            }
            await settle(pane.browser)
            try assertAuthor("David Companion", name: "gamma.txt", browser: pane.browser)
            let gammaDate = try #require(ISO8601DateFormatter().date(from: "2015-08-09T10:11:12+00:00"))
            try assertCommitCell(pane.browser.detailsPresentation().dateFormatter.string(from: gammaDate), name: "gamma.txt", columnID: .gitDateDetails, browser: pane.browser)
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

extension AppKitWindowTests.GitAuthorRealGitTests {
    @Test func actualFileAndGitDatesChangeTogetherWithoutAnotherHistoryRead() async throws {
        try await withDetailsWidthFixture { fixture in
            let primary = try AuthorRepositoryFixture(root: fixture.folder("PrimaryDateFormats"))
            let secondary = try AuthorRepositoryFixture(root: fixture.folder("CompanionDateFormats"))
            let primaryStamp = "2001-02-03T04:05:06+05:30"
            let secondaryStamp = "2010-06-07T08:09:10+00:00"
            try primary.commit("alpha.txt", author: "Primary author", date: primaryStamp, subject: "Primary commit")
            try secondary.commit("gamma.txt", author: "Companion author", date: secondaryStamp, subject: "Companion commit")
            let primaryDate = try #require(ISO8601DateFormatter().date(from: primaryStamp))
            let secondaryDate = try #require(ISO8601DateFormatter().date(from: secondaryStamp))
            try FileManager.default.setAttributes([.modificationDate: primaryDate], ofItemAtPath: primary.root.appendingPathComponent("alpha.txt").path)
            try FileManager.default.setAttributes([.modificationDate: secondaryDate], ofItemAtPath: secondary.root.appendingPathComponent("gamma.txt").path)
            var probes: [CommitFieldReadProbe] = []
            let factory: GitCommitDetails.Factory = {
                let probe = CommitFieldReadProbe(), repository = GitRepository()
                probes.append(probe)
                return GitCommitDetails(reader: { folder, items, policy in
                    await probe.record(items)
                    return try await repository.itemHistory(in: folder, items: items, commitLimit: 128, cachePolicy: policy)
                }, debounce: {})
            }
            fixture.defaults.set(true, forKey: "column.gitDateDetails")
            fixture.defaults.set("universal", forKey: "dateTimeFormat")
            UserDefaults.standard.set(true, forKey: "column.gitDateDetails")
            let controller = fixture.window(commitFactory: factory)
            controller.showWindow(nil)
            controller.navigate(primary.root)
            await controller.listingTask?.value
            await settle(controller.browser)
            controller.openCompanion(.folder(secondary.root))
            let pane = try #require(controller.companion)
            await pane.task?.value
            await settle(pane.browser)
            #expect(probes.count == 2)
            let initialFormatter = DateFormatter()
            initialFormatter.locale = Locale(identifier: "en_US_POSIX")
            initialFormatter.calendar = Calendar(identifier: .gregorian)
            initialFormatter.timeZone = .current
            initialFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
            for (browser, name, stamp) in [(controller.browser, "alpha.txt", primaryDate), (pane.browser, "gamma.txt", secondaryDate)] {
                try assertCommitCell(initialFormatter.string(from: stamp), name: name, columnID: .modified, browser: browser)
                try assertCommitCell(initialFormatter.string(from: stamp), name: name, columnID: .gitDateDetails, browser: browser)
                browser.editDetailsColumn(.created, visible: true)
            }
            controller.browser.select(urls: [primary.root.appendingPathComponent("alpha.txt")])
            pane.browser.select(urls: [secondary.root.appendingPathComponent("gamma.txt")])
            controller.browser.iconGrouping = .dateCreated
            controller.browser.groupDirection = .descending
            controller.browser.groupDateUnit = .day
            pane.browser.iconGrouping = .kind
            pane.browser.groupDirection = .ascending
            controller.browser.acceptDetailsWidths(["modified": 333, "gitDateDetails": 355])
            pane.browser.acceptDetailsWidths(["modified": 377, "gitDateDetails": 399])
            let primarySelection = controller.browser.selected.map(\.url)
            let companionSelection = pane.browser.selected.map(\.url)
            let primaryHistory = controller.history, companionHistory = pane.history
            let primaryOptions = controller.options, companionOptions = pane.options
            let primaryWidths = controller.browser.desiredDetailsWidths, companionWidths = pane.browser.desiredDetailsWidths
            let primaryColumns = controller.browser.desiredDetailsColumns, companionColumns = pane.browser.desiredDetailsColumns
            for mode in ["application", "system", "universal"] {
                fixture.defaults.set(mode, forKey: "dateTimeFormat")
                fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "dateTimeFormat")
                for (browser, name, stamp) in [(controller.browser, "alpha.txt", primaryDate), (pane.browser, "gamma.txt", secondaryDate)] {
                    let formatter = DateFormatter()
                    switch mode {
                    case "application": formatter.dateStyle = .full; formatter.timeStyle = .none
                    case "system": formatter.dateStyle = .short; formatter.timeStyle = .short
                    default:
                        formatter.locale = Locale(identifier: "en_US_POSIX")
                        formatter.calendar = Calendar(identifier: .gregorian)
                        formatter.timeZone = .current
                        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    }
                    let expected = formatter.string(from: stamp)
                    try assertCommitCell(expected, name: name, columnID: .modified, browser: browser)
                    try assertCommitCell(expected, name: name, columnID: .gitDateDetails, browser: browser)
                    if mode != "application" {
                        let entry = try #require(browser.entries.first { $0.name == name })
                        try assertCommitCell(formatter.string(from: entry.created), name: name, columnID: .created, browser: browser)
                    }
                }
                let primaryReads = await probes[0].reads, companionReads = await probes[1].reads
                #expect(primaryReads.count == 1 && companionReads.count == 1)
                #expect(controller.browser.selected.map(\.url) == primarySelection)
                #expect(pane.browser.selected.map(\.url) == companionSelection)
                #expect(controller.history == primaryHistory && pane.history == companionHistory)
                #expect(controller.options == primaryOptions && pane.options == companionOptions)
                #expect(controller.browser.desiredDetailsWidths == primaryWidths)
                #expect(pane.browser.desiredDetailsWidths == companionWidths)
                #expect(controller.browser.desiredDetailsColumns == primaryColumns && pane.browser.desiredDetailsColumns == companionColumns)
                #expect(controller.browser.iconGrouping == .dateCreated && controller.browser.groupDirection == .descending && controller.browser.groupDateUnit == .day)
                #expect(pane.browser.iconGrouping == .kind && pane.browser.groupDirection == .ascending)
            }
        }
    }
}
