// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct GitTests {
    let root = FileManager.default.temporaryDirectory.appending(component: "mx-git-\(UUID().uuidString)").path
    let service = LibGit2Service(statusCenter: StatusCenterViewModel(), readCredentials: { "" })

    init() throws {
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false)
    }

    func path(_ name: String) -> String { (root as NSString).appendingPathComponent(name) }

    @discardableResult
    func git(_ arguments: String..., in directory: String) async throws -> String {
        let config = ["-c", "user.name=Test", "-c", "user.email=test@example.invalid", "-c", "core.hooksPath=/dev/null",
                      "-c", "commit.gpgSign=false", "-c", "init.templateDir="]
        let result = await LibGit2Service.git(config + arguments, in: directory)
        try #require(result.succeeded, "git \(arguments.joined(separator: " ")): \(result.error)")
        return result.output
    }

    @Test func progressLinesParse() {
        #expect(LibGit2Service.parseProgress("Receiving objects:  45% (9/20)")! == ("Receiving objects", 9, 20))
        #expect(LibGit2Service.parseProgress("Receiving objects: 100% (20/20), done.")?.completed == 20)
        #expect(LibGit2Service.parseProgress("Enumerating objects: 5, done.") == nil)
    }

    @Test func repositoryRoundTripThroughALocalOrigin() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let repo = path("repo"), origin = path("origin.git")
        try await git("init", "--bare", "-b", "main", origin, in: root)
        try await git("init", "-b", "main", repo, in: root)
        try FileManager.default.createDirectory(atPath: repo + "/sub", withIntermediateDirectories: false)
        try Data("a".utf8).write(to: URL(fileURLWithPath: repo + "/sub/a.txt"))
        try await git("add", ".", in: repo)
        try await git("commit", "-m", "First", in: repo)
        try await git("remote", "add", "origin", origin, in: repo)

        #expect(service.getGitRepositoryPath(repo + "/sub", root: "/") == repo)
        #expect(service.getGitRepositoryPath(root, root: "/") == nil)
        await service.pushToOriginAsync(repo, "main")
        #expect(try await git("rev-parse", "main", in: origin) == git("rev-parse", "HEAD", in: repo))

        try Data("b".utf8).write(to: URL(fileURLWithPath: repo + "/sub/a.txt"))
        try Data("c".utf8).write(to: URL(fileURLWithPath: repo + "/new.txt"))
        let models = await service.getGitInformationForItems(repo, [repo + "/sub", repo + "/sub/a.txt", repo + "/new.txt"],
                                                              getStatus: true, getCommit: true)
        #expect(models[repo + "/sub"]?.status == .modified)
        #expect(models[repo + "/new.txt"]?.status == .untracked)
        #expect(models[repo + "/sub/a.txt"]?.lastCommitMessage == "First")
        #expect(models[repo + "/new.txt"]?.lastCommitSha == nil)

        try await git("commit", "-am", "Second", in: repo)
        #expect(await service.getRepositoryHead(repo) == BranchItem(name: "main", isHead: true, isRemote: false, aheadBy: 1, behindBy: 0))
        #expect(!service.validateBranchNameForRepository("MAIN", repo))
        #expect(!service.validateBranchNameForRepository("bad name", repo))
        #expect(service.validateBranchNameForRepository("feature/x", repo))

        try await git("branch", "feature", in: repo)
        try FileManager.default.removeItem(atPath: repo + "/new.txt")
        #expect(await service.checkout(repo, "feature"))
        #expect(await service.getRepositoryHeadName(repo) == "feature")
        #expect(await service.getBranchNames(repo).map(\.name).sorted() == ["feature", "main", "origin/main"])

        try await git("remote", "rename", "origin", "team", in: repo)
        try await git("push", "team", "feature:topic", in: repo)
        #expect(await service.checkout(repo, "team/topic"))
        #expect(await service.getRepositoryHeadName(repo) == "topic")
    }

    @Test func cloneReportsCompletionInTheStatusCenter() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let statusCenter = StatusCenterViewModel()
        let service = LibGit2Service(statusCenter: statusCenter, readCredentials: { "" })
        try await git("init", "-b", "main", path("source"), in: root)
        try await git("commit", "--allow-empty", "-m", "Only", in: path("source"))
        await service.cloneRepoAsync(path("source"), "source", path("copy"))
        #expect(service.getGitRepositoryPath(path("copy"), root: "/") == path("copy"))
        #expect(statusCenter.statusCenterItems.map(\.fileSystemOperationReturnResult) == [.success])
    }
}
