// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import Synchronization

// macOS: LibGit2Sharp -> the system git at /usr/bin/git, always handed its arguments as an array and never through a
// shell. The upstream name stays so the service keeps its place; it also takes over upstream's static GitHelpers half.
@MainActor
final class LibGit2Service: GitHelpers {
    struct GitResult: Sendable {
        let status: Int32
        let output: String
        let error: String
        var succeeded: Bool { status == 0 }
    }

    private static let gitResourceName = "Files:https://github.com"
    private static let gitResourceUsername = "Personal Access Token"
    private static let maxNumberOfBranches = 30
    private static let loginUrl = "https://github.com/login/device"
    // macOS: upstream's CI-injected GitHubClientId constant -> an Info.plist key the build fills from GITHUB_CLIENT_ID.
    // Dev builds leave it empty, as upstream's Dev environment does.
    private static var clientId: String { Bundle.main.object(forInfoDictionaryKey: "GitHubClientId") as? String ?? "" }
    static var canConnectToGitHub: Bool { !clientId.isEmpty }

    private let statusCenter: StatusCenterViewModel
    private let readCredentials: () -> String
    private var activeFetchCount = 0
    let isExecutingGitActionChanged = PassthroughSubject<Void, Never>()
    let gitFetchCompleted = PassthroughSubject<Void, Never>()

    private(set) var isExecutingGitAction = false {
        didSet { if oldValue != isExecutingGitAction { isExecutingGitActionChanged.send() } }
    }

    init(statusCenter: StatusCenterViewModel, readCredentials: @escaping () -> String = {
        CredentialsHelpers.getPassword(LibGit2Service.gitResourceName, LibGit2Service.gitResourceUsername)
    }) {
        self.statusCenter = statusCenter
        self.readCredentials = readCredentials
    }

    // MARK: Repository discovery

    // Probes each level for a ".git" entry without starting a process, as upstream does before asking libgit2.
    func getGitRepositoryPath(_ path: String?, root: String?) -> String? {
        guard let root, !root.isEmpty, var current = path, current.hasPrefix("/"), current != root else { return nil }
        let fileManager = FileManager.default
        while current != root, current != "/" {
            let gitPath = (current as NSString).appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: gitPath, isDirectory: &isDirectory), Self.isRepoValid(gitPath, isDirectory.boolValue) {
                return current
            }
            current = (current as NSString).deletingLastPathComponent
        }
        return nil
    }

    // A .git folder holds HEAD; a .git file (worktree, submodule) points at one with "gitdir:".
    private static func isRepoValid(_ gitPath: String, _ isDirectory: Bool) -> Bool {
        if isDirectory { return FileManager.default.fileExists(atPath: (gitPath as NSString).appendingPathComponent("HEAD")) }
        return (try? String(contentsOfFile: gitPath, encoding: .utf8))?.hasPrefix("gitdir:") == true
    }

    func isRepositoryEx(_ path: String?) -> String? {
        getGitRepositoryPath(path, root: "/")
    }

    func getOriginRepositoryName(_ path: String?) async -> String {
        guard let path, let remote = await Self.git(["remote"], in: path).output.split(separator: "\n").first else { return "" }
        let url = await Self.git(["remote", "get-url", String(remote)], in: path).output.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = url.split(separator: "/").last.map(String.init) ?? ""
        return name.hasSuffix(".git") ? String(name.dropLast(4)) : name
    }

    // MARK: Branches

    func getBranchNames(_ path: String?) async -> [BranchItem] {
        guard let path else { return [] }
        let branches = await Self.forEachRef(["refs/heads", "refs/remotes"], in: path)
        let local = branches.filter { !$0.isRemote }.prefix(Self.maxNumberOfBranches)
        let remote = branches.filter(\.isRemote).prefix(Self.maxNumberOfBranches)
        return (local + remote).sorted { $0.isHead && !$1.isHead }
    }

    func getRepositoryHead(_ path: String?) async -> BranchItem? {
        guard let path else { return nil }
        if let head = await Self.forEachRef(["refs/heads"], in: path).first(where: \.isHead) { return head }
        // A detached HEAD still has a tip; upstream shows its friendly name then.
        let detached = await Self.git(["rev-parse", "--short", "HEAD"], in: path)
        return detached.succeeded ? BranchItem(name: "(no branch)", isHead: true, isRemote: false, aheadBy: 0, behindBy: 0) : nil
    }

    func getRepositoryHeadName(_ path: String?) async -> String? {
        guard let path else { return nil }
        let result = await Self.git(["rev-parse", "--abbrev-ref", "HEAD"], in: path)
        guard result.succeeded else { return nil }
        let name = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        return name == "HEAD" ? "(no branch)" : name
    }

    // Branches newest first, as upstream orders by tip commit date; remote HEAD aliases are skipped.
    private static func forEachRef(_ patterns: [String], in path: String) async -> [BranchItem] {
        let format = "%(refname)%00%(refname:short)%00%(HEAD)%00%(upstream:track,nobracket)"
        let result = await git(["for-each-ref", "--sort=-committerdate", "--format=\(format)"] + patterns, in: path)
        guard result.succeeded else { return [] }
        return result.output.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard fields.count == 4, !fields[0].hasSuffix("/HEAD") else { return nil }
            let track = fields[3]
            return BranchItem(name: fields[1], isHead: fields[2] == "*", isRemote: fields[0].hasPrefix("refs/remotes/"),
                              aheadBy: track.firstMatch(of: /ahead (\d+)/).flatMap { Int($0.1) } ?? 0,
                              behindBy: track.firstMatch(of: /behind (\d+)/).flatMap { Int($0.1) } ?? 0)
        }
    }

    func checkout(_ repositoryPath: String?, _ branch: String?) async -> Bool {
        guard let repositoryPath, let branch,
              let checkoutBranch = await Self.forEachRef(["refs/heads", "refs/remotes"], in: repositoryPath)
                .first(where: { $0.name == branch }) else { return false }
        let headName = await getRepositoryHeadName(repositoryPath) ?? ""
        var force = false
        var isBringingChanges = false
        isExecutingGitAction = true

        if !(await Self.git(["ls-files", "--unmerged"], in: repositoryPath).output.isEmpty) {
            let option = await Self.getFor_GitMergeConflicts(checkoutBranch.name, headName)
            switch option {
            case .none:
                isExecutingGitAction = false
                return false
            case .abortMerge:
                guard await Self.git(["merge", "--abort"], in: repositoryPath).succeeded else {
                    isExecutingGitAction = false
                    return false
                }
            default: break
            }
        } else if !(await Self.git(["status", "--porcelain"], in: repositoryPath).output.isEmpty) {
            let option = await Self.getFor_GitCheckoutConflicts(checkoutBranch.name, headName)
            switch option {
            case .none:
                isExecutingGitAction = false
                return false
            case .discardChanges:
                force = true
            case .bringChanges, .stashChanges:
                // Stashing needs a signature, as upstream's BuildSignature check does.
                guard await Self.git(["stash", "push", "--include-untracked"], in: repositoryPath).succeeded else {
                    isExecutingGitAction = false
                    return false
                }
                isBringingChanges = option == .bringChanges
            case .abortMerge: break
            }
        }

        let statusOperation = GitStatusCenterOperation(.checkout, repositoryPath: repositoryPath, canProvideProgress: true,
                                                       operationTarget: checkoutBranch.name, in: statusCenter)
        let report: @Sendable (String) -> Void = { line in
            if let progress = Self.parseProgress(line) {
                statusOperation.reportProgress(progress.completed, progress.total)
            }
        }
        var result = GitOperationResult.genericError
        if checkoutBranch.isRemote {
            let arguments = ["checkout", "--progress"] + (force ? ["--force"] : [])
                + ["--track", checkoutBranch.name]
            if await Self.git(arguments, in: repositoryPath, progress: report).succeeded {
                result = .success
            }
        } else if await Self.git(["checkout", "--progress"] + (force ? ["--force"] : []) + [checkoutBranch.name, "--"],
                                 in: repositoryPath, progress: report).succeeded {
            result = .success
        }
        if result == .success, isBringingChanges, !(await Self.git(["stash", "pop"], in: repositoryPath).succeeded) {
            result = .genericError
        }
        statusOperation.complete(result == .success ? .success : .failed)
        isExecutingGitAction = false
        return result == .success
    }

    func createNewBranchAsync(_ repositoryPath: String, _ activeBranch: String) async {
        let viewModel = AddBranchDialogViewModel(repositoryPath, activeBranch, service: self)
        await viewModel.loadBranches()
        guard await AddBranchDialog(viewModel).showAsync() else { return }
        isExecutingGitAction = true
        // Upstream compares HEAD with the new name, which validation already rules out; the base branch is what has to
        // be checked out first.
        var isOnBase = await getRepositoryHeadName(repositoryPath) == viewModel.basedOn
        if !isOnBase { isOnBase = await checkout(repositoryPath, viewModel.basedOn) }
        if isOnBase {
            if await Self.git(["branch", "--", viewModel.newBranchName], in: repositoryPath).succeeded, viewModel.checkout {
                _ = await checkout(repositoryPath, viewModel.newBranchName)
            }
        }
        isExecutingGitAction = false
    }

    func deleteBranchAsync(_ repositoryPath: String?, _ activeBranch: String?, _ branchToDelete: String?) async {
        guard let repositoryPath, let activeBranch, let branchToDelete, !branchToDelete.isEmpty,
              activeBranch.caseInsensitiveCompare(branchToDelete) != .orderedSame,
              await Self.getFor_DeleteGitBranchConfirmation(branchToDelete) else { return }
        isExecutingGitAction = true
        _ = await Self.git(["branch", "-D", "--", branchToDelete], in: repositoryPath)
        isExecutingGitAction = false
    }

    // Upstream's RegexHelpers.GitBranchName.
    private static let gitBranchName = try! NSRegularExpression(
        pattern: #"^(?!/)(?!.*//)[^\000-\037\177 ~^:?*\[]+(?!.*\.\.)(?!.*@\{)(?!.*\\)(?<!/\.)(?<!\.)(?<!/)(?<!\.lock)$"#)

    func validateBranchNameForRepository(_ branchName: String, _ repositoryPath: String) -> Bool {
        guard !branchName.isEmpty, getGitRepositoryPath(repositoryPath, root: "/") != nil,
              Self.gitBranchName.firstMatch(in: branchName, range: NSRange(branchName.startIndex..., in: branchName)) != nil
        else { return false }
        // ponytail: blocks the main actor for one short for-each-ref per keystroke, as upstream opens the repository.
        let names = Self.gitSync(["for-each-ref", "--format=%(refname:short)", "refs/heads", "refs/remotes"], in: repositoryPath)
        return !names.split(separator: "\n").contains { $0.caseInsensitiveCompare(branchName) == .orderedSame }
    }

    // MARK: Network operations

    func fetchOriginAsync(_ repositoryPath: String?, reportProgress: Bool) async {
        guard let repositoryPath else { return }
        let statusOperation = reportProgress
            ? GitStatusCenterOperation(.fetch, repositoryPath: repositoryPath, canProvideProgress: true, in: statusCenter)
            : nil
        activeFetchCount += 1
        isExecutingGitAction = true
        let token = getSavedCredentials()
        let remotes = await Self.git(["remote"], in: repositoryPath).output.split(separator: "\n").map(String.init)
        var hasFetchFailure = false
        for (index, remote) in remotes.enumerated() where !Task.isCancelled {
            let start = Double(index) * 100 / Double(remotes.count)
            let end = Double(index + 1) * 100 / Double(remotes.count)
            // An unreachable remote must not keep the others from being fetched.
            let result = await Self.git(["fetch", "--prune", "--progress", remote], in: repositoryPath, token: token) { line in
                if let progress = Self.parseProgress(line), progress.stage.hasSuffix("Receiving objects") {
                    statusOperation?.reportProgress(progress.completed, progress.total, startPercentage: start, endPercentage: end)
                }
            }
            hasFetchFailure = hasFetchFailure || !result.succeeded
        }
        activeFetchCount -= 1
        isExecutingGitAction = activeFetchCount > 0
        statusOperation?.complete(Task.isCancelled ? .cancelled : hasFetchFailure ? .failed : .success)
        if !Task.isCancelled { gitFetchCompleted.send() }
    }

    func pullOriginAsync(_ repositoryPath: String?) async {
        guard let repositoryPath else { return }
        let statusOperation = GitStatusCenterOperation(.pull, repositoryPath: repositoryPath, canProvideProgress: true, in: statusCenter)
        isExecutingGitAction = true
        let (result, message) = await pullOriginCoreAsync(repositoryPath, statusOperation, 0, 100)
        await handlePullResultAsync(result, message, repositoryPath)
        statusOperation.complete(result == .success ? .success : .failed)
        isExecutingGitAction = false
    }

    func pushToOriginAsync(_ repositoryPath: String?, _ branchName: String?) async {
        guard let repositoryPath, let branchName, !branchName.isEmpty else { return }
        let statusOperation = GitStatusCenterOperation(.push, repositoryPath: repositoryPath, canProvideProgress: true, in: statusCenter)
        isExecutingGitAction = true
        let result = await pushToOriginCoreAsync(repositoryPath, branchName, statusOperation, 0, 100)
        if result == .authorizationError, await Self.isGitHubRemote(repositoryPath) { await requireGitAuthenticationAsync() }
        statusOperation.complete(result == .success ? .success : .failed)
        isExecutingGitAction = false
    }

    func syncOriginAsync(_ repositoryPath: String?, _ branchName: String?) async {
        guard let repositoryPath, let branchName, !branchName.isEmpty else { return }
        let statusOperation = GitStatusCenterOperation(.sync, repositoryPath: repositoryPath, canProvideProgress: true, in: statusCenter)
        isExecutingGitAction = true
        var (result, message) = await pullOriginCoreAsync(repositoryPath, statusOperation, 0, 50)
        await handlePullResultAsync(result, message, repositoryPath)
        if result == .success {
            result = await pushToOriginCoreAsync(repositoryPath, branchName, statusOperation, 50, 100)
            if result == .authorizationError, await Self.isGitHubRemote(repositoryPath) { await requireGitAuthenticationAsync() }
        }
        statusOperation.complete(result == .success ? .success : .failed)
        isExecutingGitAction = false
    }

    private func pullOriginCoreAsync(_ repositoryPath: String, _ statusOperation: GitStatusCenterOperation,
                                     _ startPercentage: Double, _ endPercentage: Double) async -> (GitOperationResult, String?) {
        let fetchEndPercentage = startPercentage + (endPercentage - startPercentage) * 0.8
        let result = await Self.git(["pull", "--progress"], in: repositoryPath, token: getSavedCredentials()) { line in
            guard let progress = Self.parseProgress(line) else { return }
            if progress.stage.hasSuffix("Receiving objects") {
                statusOperation.reportProgress(progress.completed, progress.total, startPercentage: startPercentage,
                                               endPercentage: fetchEndPercentage)
            } else if progress.stage.hasSuffix("Updating files") {
                statusOperation.reportProgress(progress.completed, progress.total, startPercentage: fetchEndPercentage,
                                               endPercentage: endPercentage)
            }
        }
        if result.succeeded { return (.success, nil) }
        if result.error.contains("would be overwritten") { return (.uncommittedChangesError, result.error) }
        return (Self.isAuthorizationError(result.error) ? .authorizationError : .genericError, result.error)
    }

    private func pushToOriginCoreAsync(_ repositoryPath: String, _ branchName: String, _ statusOperation: GitStatusCenterOperation,
                                       _ startPercentage: Double, _ endPercentage: Double) async -> GitOperationResult {
        let progressRange = endPercentage - startPercentage
        let deltafyingStartPercentage = startPercentage + progressRange * 0.25
        let transferStartPercentage = startPercentage + progressRange * 0.5
        // An untracked branch is set to track the same name on origin, as upstream does before pushing.
        let remote = await Self.git(["config", "--get", "branch.\(branchName).remote"], in: repositoryPath).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let merge = await Self.git(["config", "--get", "branch.\(branchName).merge"], in: repositoryPath).output
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let isTracking = !remote.isEmpty && !merge.isEmpty
        let arguments = ["push", "--progress"] + (isTracking ? [] : ["--set-upstream"])
            + [isTracking ? remote : "origin", "refs/heads/\(branchName):\(isTracking ? merge : "refs/heads/\(branchName)")"]
        let result = await Self.git(arguments, in: repositoryPath, token: getSavedCredentials()) { line in
            guard let progress = Self.parseProgress(line) else { return }
            let range: (Double, Double)? = switch true {
            case progress.stage.hasSuffix("Counting objects"): (startPercentage, deltafyingStartPercentage)
            case progress.stage.hasSuffix("Compressing objects"): (deltafyingStartPercentage, transferStartPercentage)
            case progress.stage.hasSuffix("Writing objects"): (transferStartPercentage, endPercentage)
            default: nil
            }
            if let range {
                statusOperation.reportProgress(progress.completed, progress.total, startPercentage: range.0, endPercentage: range.1)
            }
        }
        if result.succeeded { return .success }
        return Self.isAuthorizationError(result.error) ? .authorizationError : .genericError
    }

    private func handlePullResultAsync(_ result: GitOperationResult, _ message: String?, _ repositoryPath: String) async {
        if result == .authorizationError {
            if await Self.isGitHubRemote(repositoryPath) { await requireGitAuthenticationAsync() }
        } else if result == .genericError || result == .uncommittedChangesError {
            await Self.showMessage("GitError".getLocalizedResource(), result == .uncommittedChangesError
                ? "PullUncommittedChangesError".getLocalizedResource()
                : message?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        }
    }

    private static func isAuthorizationError(_ message: String) -> Bool {
        ["Authentication failed", "could not read Username", "terminal prompts disabled", "status code: 401", "403"]
            .contains { message.localizedCaseInsensitiveContains($0) }
    }

    // macOS: the device flow only signs in to github.com, so other remotes never ask for it.
    private static func isGitHubRemote(_ repositoryPath: String) async -> Bool {
        await git(["remote", "-v"], in: repositoryPath).output.contains("github.com")
    }

    // MARK: Authentication

    func requireGitAuthenticationAsync() async {
        let clientId = Self.clientId
        guard !clientId.isEmpty else {
            await Self.getFor_GitHubConnectionError()
            return
        }
        struct DeviceCode: Decodable {
            let user_code: String
            let device_code: String
            let interval: Int
            let expires_in: Int
        }
        guard let codeData = try? await Self.postGitHub("https://github.com/login/device/code", ["client_id": clientId, "scope": "repo"]),
              let code = try? JSONDecoder().decode(DeviceCode.self, from: codeData) else {
            await Self.getFor_GitHubConnectionError()
            return
        }
        let viewModel = GitHubLoginDialogViewModel(code.user_code, "ConnectGitHubDescription".getLocalizedResource(), Self.loginUrl)
        let dialog = GitHubLoginDialog(viewModel)
        let poll = Task { @MainActor in
            var expiresIn = code.expires_in
            while !Task.isCancelled, expiresIn > 0 {
                try? await Task.sleep(for: .seconds(code.interval))
                expiresIn -= code.interval
                guard !Task.isCancelled,
                      let data = try? await Self.postGitHub("https://github.com/login/oauth/access_token", [
                          "client_id": clientId, "device_code": code.device_code,
                          "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
                      ]),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    dialog.hide()
                    return
                }
                if let error = json["error"] as? String {
                    if error == "authorization_pending" || error == "slow_down" { continue }
                    dialog.hide()
                    return
                }
                guard let token = json["access_token"] as? String else { continue }
                CredentialsHelpers.savePassword(Self.gitResourceName, Self.gitResourceUsername, token)
                viewModel.subtitle = "AuthorizationSucceded".getLocalizedResource()
                viewModel.loginConfirmed = true
                return
            }
        }
        await dialog.showAsync()
        poll.cancel()
    }

    private static func postGitHub(_ url: String, _ form: [String: String]) async throws -> Data {
        var components = URLComponents()
        components.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data((components.percentEncodedQuery ?? "").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    func removeSavedCredentials() {
        CredentialsHelpers.deleteSavedPassword(Self.gitResourceName, Self.gitResourceUsername)
    }

    func getSavedCredentials() -> String {
        readCredentials()
    }

    // MARK: Item information

    func getGitInformationForItems(_ repositoryPath: String, _ paths: [String], getStatus: Bool, getCommit: Bool) async
        -> [String: GitItemModel] {
        let root = URL(fileURLWithPath: repositoryPath).resolvingSymlinksInPath().path
        func relative(_ path: String) -> String? {
            let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            if resolved == root { return "" }
            return resolved.hasPrefix(root + "/") ? String(resolved.dropFirst(root.count + 1)) : nil
        }
        var changes: [(path: String, kind: ChangeKind)] = []
        if getStatus {
            let folders = Set(paths.compactMap { relative(($0 as NSString).deletingLastPathComponent) })
            let output = await Self.git(["-c", "core.fsmonitor=false", "status", "--porcelain=v1", "-z", "--no-renames", "--untracked-files=all", "--"]
                + folders.map { $0.isEmpty ? "." : $0 }, in: root).output
            changes = output.split(separator: "\0").compactMap { entry in
                guard entry.count > 3 else { return nil }
                return (String(entry.dropFirst(3)), Self.changeKind(String(entry.prefix(2))))
            }
        }
        var models: [String: GitItemModel] = [:]
        for path in paths {
            guard let relativePath = relative(path) else { continue }
            var model = GitItemModel(path: relativePath)
            if getStatus {
                // A folder takes the status of its first changed descendant, as upstream's prefix match does.
                let kind = changes.first { change in
                    relativePath.isEmpty || change.path == relativePath || change.path.hasPrefix(relativePath + "/")
                }?.kind ?? .unmodified
                model.status = kind
                model.statusHumanized = switch kind {
                case .added: "Added".getLocalizedResource()
                case .deleted: "Deleted".getLocalizedResource()
                case .modified: "Modified".getLocalizedResource()
                case .untracked: "Untracked".getLocalizedResource()
                default: nil
                }
            }
            if getCommit {
                // ponytail: one `git log -1` per item, like upstream's per-item history walk; a single log walk over all
                // paths is the upgrade if large folders load slowly.
                let fields = await Self.git(["log", "-1", "--format=%H%x00%an%x00%at%x00%s", "--", relativePath.isEmpty ? "." : relativePath],
                                            in: root).output.trimmingCharacters(in: .newlines).components(separatedBy: "\0")
                if fields.count == 4 {
                    model.lastCommitSha = fields[0]
                    model.lastCommitAuthor = fields[1]
                    model.lastCommitDate = TimeInterval(fields[2]).map(Date.init(timeIntervalSince1970:))
                    model.lastCommitMessage = fields[3]
                }
            }
            models[path] = model
        }
        return models
    }

    // Porcelain XY codes against HEAD, index and working tree together, as upstream's Diff.Compare does.
    private static func changeKind(_ code: String) -> ChangeKind {
        switch code {
        case "??": .untracked
        case "!!": .ignored
        case _ where code.contains("U") || code == "AA" || code == "DD": .conflicted
        case _ where code.contains("A"): .added
        case _ where code.contains("D"): .deleted
        default: .modified
        }
    }

    // MARK: Repositories

    func initializeRepositoryAsync(_ path: String?) async {
        guard let path, !path.isEmpty else { return }
        if !(await Self.git(["init", "--", path], in: path)).succeeded {
            await Self.showMessage("Error".getLocalizedResource(), "CannotInitializeGitRepo".getLocalizedResource())
        }
    }

    // Upstream's GitHubRepositoryRegex.
    private static let gitHubRepositoryRegex = try! NSRegularExpression(
        pattern: #"^(?:https?:\/\/)?(?:www\.)?(?<domain>github|gitlab)\.com\/(?<user>[^\/]+)\/(?<repo>[^\/]+?)(?=\.git|\/|$)(?:\.git)?(?:\/)?"#,
        options: .caseInsensitive)

    func getRepoInfo(_ url: String) -> (repoUrl: String, repoName: String) {
        guard let match = Self.gitHubRepositoryRegex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) else {
            return ("", "")
        }
        func group(_ name: String) -> String { Range(match.range(withName: name), in: url).map { String(url[$0]) } ?? "" }
        return ("https://\(group("domain")).com/\(group("user"))/\(group("repo"))", group("repo"))
    }

    func isValidRepoUrl(_ url: String) -> Bool {
        Self.gitHubRepositoryRegex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    func cloneRepoAsync(_ repoUrl: String, _ repoName: String, _ targetDirectory: String) async {
        var task: Task<GitResult, Never>?
        let statusOperation = GitStatusCenterOperation(.clone, repositoryPath: targetDirectory, canProvideProgress: true,
                                                       operationTarget: repoName, cancel: { task?.cancel() }, in: statusCenter)
        let token = URL(string: repoUrl)?.host?.lowercased() == "github.com" ? getSavedCredentials() : nil
        let clone = Task {
            await Self.git(["clone", "--progress", "--", repoUrl, targetDirectory], in: nil, token: token) { line in
                guard let progress = Self.parseProgress(line) else { return }
                if progress.stage.hasSuffix("Receiving objects") {
                    statusOperation.reportProgress(progress.completed, progress.total, endPercentage: 80, reportTotalItems: true)
                } else if progress.stage.hasSuffix("Updating files") {
                    statusOperation.reportProgress(progress.completed, progress.total, startPercentage: 80, endPercentage: 100)
                }
            }
        }
        task = clone
        let result = await clone.value
        if clone.isCancelled {
            statusOperation.complete(.cancelled)
        } else if result.succeeded {
            statusOperation.complete(.success)
        } else {
            statusOperation.complete(.failed)
            await Self.showMessage("CannotCloneRepoTitle".getLocalizedResource(),
                                   result.error.trimmingCharacters(in: .whitespacesAndNewlines), button: "OK")
        }
    }

    // MARK: Process

    // git's progress lines, such as "Receiving objects:  45% (9/20)".
    nonisolated static func parseProgress(_ line: String) -> (stage: String, completed: Int64, total: Int64)? {
        guard let match = line.firstMatch(of: /^(.+?):\s+\d+% \((\d+)\/(\d+)\)/),
              let completed = Int64(match.output.2), let total = Int64(match.output.3) else { return nil }
        return (String(match.output.1), completed, total)
    }

    private nonisolated static func makeProcess(_ arguments: [String], in directory: String?, token: String?) -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true) }
        var environment = ProcessInfo.processInfo.environment
        // No terminal to prompt on, and English output for the progress and error matching above.
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["LC_ALL"] = "C"
        // macOS: the listing's `git status` would otherwise take index.lock for its optional index refresh
        // and race a checkout's `stash pop`; libgit2 upstream reads without that lock.
        environment["GIT_OPTIONAL_LOCKS"] = "0"
        if let token, !token.isEmpty {
            // The token travels in the environment, scoped to github.com, never in argv where `ps` shows it.
            environment["GIT_CONFIG_COUNT"] = "1"
            environment["GIT_CONFIG_KEY_0"] = "http.https://github.com/.extraheader"
            environment["GIT_CONFIG_VALUE_0"] = "Authorization: Basic \(Data("x-access-token:\(token)".utf8).base64EncodedString())"
        }
        process.environment = environment
        return process
    }

    // Runs git off the main actor, reading stdout and stderr at the same time so neither pipe fills and stalls it.
    // Cancelling the calling task terminates the process.
    @concurrent
    nonisolated static func git(_ arguments: [String], in directory: String?, token: String? = nil,
                                progress: (@Sendable (String) -> Void)? = nil) async -> GitResult {
        let process = makeProcess(arguments, in: directory, token: token)
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        process.standardInput = FileHandle.nullDevice
        // waitUntilExit can miss the exit on a dispatch thread; the termination handler cannot.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }
        do { try process.run() } catch { return GitResult(status: -1, output: "", error: error.localizedDescription) }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                DispatchQueue.global().async {
                    let errorData = Mutex(Data())
                    let errorDone = DispatchSemaphore(value: 0)
                    DispatchQueue.global().async {
                        while case let chunk = error.fileHandleForReading.availableData, !chunk.isEmpty {
                            errorData.withLock { $0.append(chunk) }
                            String(decoding: chunk, as: UTF8.self).split(whereSeparator: \.isNewline).forEach { progress?(String($0)) }
                        }
                        errorDone.signal()
                    }
                    let outputData = output.fileHandleForReading.readDataToEndOfFile()
                    errorDone.wait()
                    exited.wait()
                    continuation.resume(returning: GitResult(
                        status: process.terminationStatus, output: String(decoding: outputData, as: UTF8.self),
                        error: errorData.withLock { String(decoding: $0, as: UTF8.self) }))
                }
            }
        } onCancel: {
            process.terminate()
        }
    }

    private nonisolated static func gitSync(_ arguments: [String], in directory: String) -> String {
        let process = makeProcess(arguments, in: directory, token: nil)
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return "" }
        return String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    // MARK: Dialogs

    // macOS: DynamicDialog -> NSAlert, as a sheet on the key window when there is one.
    static func show(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        // macOS: an app in the background has no key or main window; fall back to its front visible window so the alert stays a sheet.
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow ?? NSApp.orderedWindows.first(where: { $0.isVisible && !($0 is NSPanel) })
        else { return alert.runModal() }
        return await alert.beginSheetModal(for: window)
    }

    // macOS: DynamicDialog's option ListView -> radio buttons in the alert's accessory view.
    private static func chooseOption(title: String, subtitle: String, primary: String, options: [String]) async -> Int? {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = subtitle
        alert.addButton(withTitle: primary)
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        let buttons = options.map { NSButton(radioButtonWithTitle: $0, target: nil, action: nil) }
        buttons.first?.state = .on
        let stack = NSStackView(views: buttons)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        guard await show(alert) == .alertFirstButtonReturn else { return nil }
        return buttons.firstIndex { $0.state == .on }
    }

    private static func getFor_GitCheckoutConflicts(_ checkoutBranchName: String, _ headBranchName: String) async -> GitCheckoutOptions {
        let index = await chooseOption(
            title: "SwitchBranch".getLocalizedResource(), subtitle: "UncommittedChanges".getLocalizedResource(),
            primary: "Switch".getLocalizedResource(), options: [
                "BringChanges".getLocalizedFormatResource(checkoutBranchName),
                "StashChanges".getLocalizedFormatResource(headBranchName),
                "DiscardChanges".getLocalizedResource()
            ])
        return index.flatMap(GitCheckoutOptions.init(rawValue:)) ?? .none
    }

    private static func getFor_GitMergeConflicts(_ checkoutBranchName: String, _ headBranchName: String) async -> GitCheckoutOptions {
        let index = await chooseOption(
            title: "SwitchBranch".getLocalizedResource(), subtitle: "MergeInProgress".getLocalizedResource(),
            primary: "Confirm".getLocalizedResource(), options: [
                "AbortMergeAndSwitch".getLocalizedFormatResource(checkoutBranchName),
                "StayAndResolveConflicts".getLocalizedFormatResource(headBranchName)
            ])
        return index == 0 ? .abortMerge : .none
    }

    private static func getFor_GitHubConnectionError() async {
        await showMessage("Error".getLocalizedResource(), "CannotReachGitHubError".getLocalizedResource())
    }

    private static func showMessage(_ title: String, _ message: String, button: String = "Close") async {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: button.getLocalizedResource())
        _ = await show(alert)
    }

    private static func getFor_DeleteGitBranchConfirmation(_ branchName: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "GitDeleteBranch".getLocalizedResource()
        alert.informativeText = "GitDeleteBranchSubtitle".getLocalizedFormatResource(branchName)
        alert.addButton(withTitle: "OK".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        return await show(alert) == .alertFirstButtonReturn
    }
}
