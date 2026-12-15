// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class AddBranchDialogViewModel {
    private let repositoryPath: String
    private let service: any IVersionControlService
    var changed: (() -> Void)?

    var newBranchName = "" {
        didSet {
            guard newBranchName != oldValue else { return }
            isBranchValid = !newBranchName.trimmingCharacters(in: .whitespaces).isEmpty
                && service.validateBranchNameForRepository(newBranchName, repositoryPath)
            changed?()
        }
    }
    private(set) var isBranchValid = false
    var basedOn: String
    var checkout = true
    var showWarningTip: Bool { !newBranchName.isEmpty && !isBranchValid }
    private(set) var branches: [String] = []

    init(_ repositoryPath: String, _ activeBranch: String, service: any IVersionControlService) {
        self.repositoryPath = repositoryPath
        self.service = service
        basedOn = activeBranch
    }

    func loadBranches() async {
        branches = await service.getBranchNames(repositoryPath).map(\.name)
        changed?()
    }
}
