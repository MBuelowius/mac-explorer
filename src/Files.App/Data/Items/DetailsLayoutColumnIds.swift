// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
enum DetailsLayoutColumnIds {
    static let icon = "Icon"
    static let name = "System.ItemNameDisplay"
    static let gitStatus = "Files.Git.Status"
    static let gitLastCommitDate = "Files.Git.LastCommitDate"
    static let gitLastCommitMessage = "Files.Git.LastCommitMessage"
    static let gitCommitAuthor = "Files.Git.CommitAuthor"
    static let gitLastCommitSha = "Files.Git.LastCommitSha"
    static let tag = "Files.Tags"
    static let path = "System.ItemPathDisplay"
    static let originalPath = "System.Recycle.DeletedFrom"
    static let dateDeleted = "System.Recycle.DateDeleted"
    static let dateModified = "System.DateModified"
    static let dateCreated = "System.DateCreated"
    static let itemType = "System.ItemTypeText"
    static let size = "System.Size"
    static let status = "System.StorageProviderUIStatus"

    static var builtIn: [String] { DetailsLayoutColumnDefinitions.builtIn.map(\.id) }
}
