import Foundation
import ExplorerCore

struct TagEditSession: Sendable {
    let scope: TagMutationScope
    let snapshots: [FileTags.Snapshot]

    var commonTags: [FileTag] {
        snapshots.first?.tags.filter { tag in
            snapshots.allSatisfy { $0.tags.contains { $0.name == tag.name } }
        } ?? []
    }

    func replacingCommonTags(_ tokens: [String], knownTags: [FileTag]) -> [TagChange] {
        let names = tokens.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let common = commonTags.map(\.name)
        return snapshots.map { snapshot in
            let requested = names.map { name in
                knownTags.first { $0.name == name } ?? snapshot.tags.first { $0.name == name } ?? FileTag(name)
            }
            return TagChange(snapshot: snapshot, replacement: snapshot.tags.filter {
                !common.contains($0.name) && !names.contains($0.name)
            } + requested)
        }
    }

    func removingExactName(_ name: String) throws -> [TagChange] {
        try snapshots.compactMap { try TagChange.removing(name, from: $0) }
    }

    func toggling(_ tag: FileTag) -> [TagChange] {
        let remove = snapshots.allSatisfy { $0.tags.contains { $0.name == tag.name } }
        return snapshots.map { snapshot in
            TagChange(snapshot: snapshot, replacement: snapshot.tags.filter { $0.name != tag.name } + (remove ? [] : [tag]))
        }
    }
}

@MainActor
struct TagEditOrigin {
    let windowID: UUID
    let navigationID: UUID
    let paneID: ObjectIdentifier
    let targetURLs: [URL]
    let root: URL
    let excludedRoots: [URL]
    let isCurrent: @MainActor () -> Bool
}

func tagEditFailureMessage(_ error: any Error) -> String {
    if error is CancellationError { return "Tag preparation was cancelled before writing." }
    if let failure = error as? TagMetadataQuery.Failure {
        switch failure {
        case .invalidRoot(_), .emptyRoots: return "Tag editing requires an explicit ordinary folder."
        case .nonlocalRoot(_): return "Tag editing is available only on eligible local volumes."
        case .ubiquitousRoot(_): return "This cloud folder is not eligible for local tag editing."
        case .unavailableRootMetadata(_): return "Required local folder metadata is unavailable."
        default: return "The selected folder could not be prepared for tag editing."
        }
    }
    guard let failure = error as? TagMutationFailure else { return error.localizedDescription }
    let reason: String
    switch failure {
    case .excluded: reason = "The selected item or root is excluded from local tag editing."
    case .unavailableMetadata: reason = "Required local file metadata is unavailable."
    case .outsideScope: reason = "The selected item is outside its captured folder scope."
    case .symbolicLink: reason = "Symbolic links cannot be edited here."
    case .unsupportedType: reason = "Only regular files and folders support this tag editor."
    case .multipleLinks: reason = "Files with multiple hard links cannot be edited here."
    case .changedIdentity: reason = "The selected file was replaced. Prepare the selection again."
    case .changedAttribute: reason = "Tags changed after preparation. Prepare the selection again."
    case .oversizedAttribute: reason = "The existing tag attribute exceeds the supported size."
    case .unstableAttribute: reason = "The tag attribute changed while being read."
    case .mixedUndoGroup: reason = "Tag Undo cannot be combined with filesystem Undo."
    }
    return reason
}

func tagEditOutcomeMessage(_ result: TagMutationResult) -> String {
    switch result.outcome {
    case .changed: return "Tags changed."
    case .unchanged: return "Tags already match."
    case .rejectedConflict: return "The file, its tags or its eligibility changed. This attempt did not write tags."
    case .failedBeforeWrite: return "Tags could not be written. This attempt did not change tags."
    case .cancelledBeforeWrite: return "Cancelled before this item was changed."
    case .writeSucceededUnverified: return "The tag write succeeded, but its final state could not be verified. Undo was held for inspection."
    }
}

@MainActor
struct DetailsTagRemovalRequest {
    let entry: FileEntry
    let tag: FileTag
    let isCurrent: @MainActor () -> Bool
}
