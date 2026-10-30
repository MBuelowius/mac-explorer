import Foundation
import Testing
@testable import ExplorerCore

// Supplied values only: no query, filesystem metadata, run loop or timing boundary.
private let scopedRoot = URL(fileURLWithPath: "/scoped-tag-fixture", isDirectory: true)
private let scopedFirst = URL(fileURLWithPath: "/scoped-tag-fixture/one/shared.txt", isDirectory: false)
private let scopedSecond = URL(fileURLWithPath: "/scoped-tag-fixture/two/shared.txt", isDirectory: false)

private func scopedResult(
    urls: [URL] = [scopedFirst],
    completion: TagMetadataQuery.Completion = .finishedGathering,
    exclusions: [TagMetadataQuery.Exclusion: Int] = [:]
) -> TagMetadataQuery.Result {
    TagMetadataQuery.Result(urls: urls, completion: completion,
                          snapshotResultCount: completion == .candidateLimitReached ? 12 : 9,
                          duplicateURLCount: 2, candidateMetadataReadCount: 7,
                          unreadSnapshotCandidateCount: completion == .candidateLimitReached ? 3 : 0,
                          exclusions: exclusions)
}

private enum ScopedResultFailure: LocalizedError {
    case denied
    var errorDescription: String? { "Fixture access denied" }
}

struct ScopedTagResultsTests {
    @Test func rejectsEmptyTag() {
        var state = ScopedTagResults()
        #expect(throws: ScopedTagResults.ValidationError.emptyTag) {
            try state.begin(tag: "", roots: [scopedRoot])
        }
        #expect(state == ScopedTagResults())
    }

    @Test func rejectsEmptyRootsWithoutFallback() {
        var state = ScopedTagResults()
        #expect(throws: ScopedTagResults.ValidationError.emptyRoots) {
            try state.begin(tag: "Work", roots: [])
        }
        #expect(state.request == nil)
        #expect(state.phase == .idle)
    }

    @Test func rejectsNonFileRootEvenInMixedRoots() throws {
        var state = ScopedTagResults()
        let remote = try #require(URL(string: "https://example.invalid/scope"))
        #expect(throws: ScopedTagResults.ValidationError.invalidRoot(remote)) {
            try state.begin(tag: "Work", roots: [scopedRoot, remote])
        }
        #expect(state == ScopedTagResults())
    }

    @Test func rejectsFileURLSyntaxTheQueryCannotAccept() throws {
        for spelling in ["file://remote.invalid/scope", "file:///scope?query", "file:///scope#fragment",
                         "file://user@localhost/scope", "file://localhost:42/scope", "file:relative"] {
            let url = try #require(URL(string: spelling))
            var state = ScopedTagResults()
            #expect(throws: ScopedTagResults.ValidationError.invalidRoot(url)) {
                try state.begin(tag: "Work", roots: [url])
            }
            #expect(state == ScopedTagResults())
        }
    }

    @Test func preservesExactTagAndSelectedRootSpellings() throws {
        let root = URL(fileURLWithPath: "/not-read/../Selected Folder", isDirectory: true)
        let alias = try #require(URL(string: "file://localhost/another-selected-folder/"))
        let roots = [root, alias, root]
        for tag in [" Work ", "work", "WORK", "*?", " \t", "Cafe\u{301}", "Café"] {
            var state = ScopedTagResults()
            let request = try state.begin(tag: tag, roots: roots)
            #expect(Array(request.tag.utf8) == Array(tag.utf8))
            #expect(request.roots.map(\.absoluteString) == roots.map(\.absoluteString))
            #expect(state.request == request)
            #expect(state.phase == .loading)
        }
    }

    @Test func rejectsNULRootWithoutReplacingRequest() throws {
        let invalid = [try #require(URL(string: "file:///not-read/Root%00suffix")),
                       URL(fileURLWithPath: "/not-read/Root\0suffix", isDirectory: true)]
        for root in invalid {
            var state = ScopedTagResults()
            let request = try state.begin(tag: "Work", roots: [scopedRoot])
            state.succeed(scopedResult(), for: request.id)
            state.select([scopedFirst], for: request.id)
            let before = state
            #expect(throws: ScopedTagResults.ValidationError.invalidRoot(root)) {
                try state.begin(tag: "Other", roots: [root])
            }
            #expect(state == before)
        }
    }

    @Test func preservesLiteralPercent00Root() throws {
        let root = URL(fileURLWithPath: "/not-read/Root%00suffix", isDirectory: true)
        var state = ScopedTagResults()
        let request = try state.begin(tag: "Work", roots: [root])
        #expect(root.path(percentEncoded: false) == "/not-read/Root%00suffix/")
        #expect(request.roots == [root])
        #expect(state.phase == .loading)
    }

    @Test func validationDoesNotRequireExistenceOrDirectoryMetadata() throws {
        var state = ScopedTagResults()
        let root = URL(fileURLWithPath: "/not-created-scoped-tag-fixture/no-directory-hint", isDirectory: false)
        let request = try state.begin(tag: "Work", roots: [root])
        #expect(request.roots == [root])
        #expect(state.phase == .loading)
    }

    @Test func invalidReplacementLeavesFinishedStateAndSelectionUnchanged() throws {
        var state = ScopedTagResults()
        let request = try state.begin(tag: "Work", roots: [scopedRoot])
        state.succeed(scopedResult(), for: request.id)
        state.select([scopedFirst], for: request.id)
        let before = state
        #expect(throws: ScopedTagResults.ValidationError.emptyRoots) {
            try state.begin(tag: "Other", roots: [])
        }
        #expect(state == before)
    }

    @Test func newerRequestRejectsStaleSuccessAndFailureWhileLoadingAndFinished() throws {
        var state = ScopedTagResults()
        let a = try state.begin(tag: "A", roots: [scopedRoot])
        let b = try state.begin(tag: "B", roots: [scopedRoot])
        #expect(a.id != b.id)
        let loading = state
        #expect(state.succeed(scopedResult(), for: a.id) == false)
        #expect(state.fail(ScopedResultFailure.denied, for: a.id) == false)
        #expect(state == loading)
        #expect(state.succeed(scopedResult(urls: [scopedSecond]), for: b.id) == true)
        state.select([scopedSecond], for: b.id)
        let finished = state
        #expect(state.succeed(scopedResult(), for: a.id) == false)
        #expect(state.fail(ScopedResultFailure.denied, for: a.id) == false)
        #expect(state.select([scopedFirst], for: a.id) == false)
        #expect(state == finished)
    }

    @Test func cancellationRejectsLateSuccessFailureAndSelection() throws {
        var state = ScopedTagResults()
        let request = try state.begin(tag: "Work", roots: [scopedRoot])
        #expect(state.cancel(request.id) == true)
        let cancelled = state
        #expect(state.phase == .cancelled)
        #expect(state.succeed(scopedResult(), for: request.id) == false)
        #expect(state.fail(ScopedResultFailure.denied, for: request.id) == false)
        #expect(state.select([scopedFirst], for: request.id) == false)
        #expect(state.cancel(request.id) == false)
        #expect(state == cancelled)
    }

    @Test func staleCancellationDoesNotCancelReplacement() throws {
        var state = ScopedTagResults()
        let a = try state.begin(tag: "A", roots: [scopedRoot])
        let b = try state.begin(tag: "B", roots: [scopedRoot])
        let before = state
        #expect(state.cancel(a.id) == false)
        #expect(state == before)
        #expect(state.cancel(b.id) == true)
    }

    @Test func retainsProviderURLsCompletionCountsAndEveryExclusion() throws {
        let result = TagMetadataQuery.Result(
            urls: [scopedSecond, scopedFirst], completion: .candidateLimitReached,
            snapshotResultCount: 50, duplicateURLCount: 3, candidateMetadataReadCount: 32,
            unreadSnapshotCandidateCount: 9,
            exclusions: [.missingResultURL: 1, .invalidResultURL: 2, .outsideRoots: 3,
                         .ubiquitousItem: 4, .nonlocalVolume: 5, .symbolicLink: 6,
                         .unavailableMetadata: 7, .metadataReadFailed: 8]
        )
        var state = ScopedTagResults()
        let request = try state.begin(tag: "Work", roots: [scopedRoot])
        #expect(state.succeed(result, for: request.id) == true)
        #expect(state.result == result)
        #expect(state.result?.urls == [scopedSecond, scopedFirst])
        #expect(state.result?.coverage == .partialIndexedCandidates)
    }

    @Test func finishedExcludedCappedEmptyFailedAndCancelledStayDistinct() throws {
        var phases: [ScopedTagResults.Phase] = []
        let results = [scopedResult(), scopedResult(exclusions: [.unavailableMetadata: 1]),
                       scopedResult(completion: .candidateLimitReached), scopedResult(urls: [])]
        for result in results {
            var state = ScopedTagResults()
            let request = try state.begin(tag: "Work", roots: [scopedRoot])
            state.succeed(result, for: request.id)
            phases.append(state.phase)
            #expect(state.result?.coverage == result.coverage)
        }
        var failed = ScopedTagResults()
        let request = try failed.begin(tag: "Work", roots: [scopedRoot])
        failed.fail(ScopedResultFailure.denied, for: request.id)
        phases.append(failed.phase)
        var cancelled = ScopedTagResults()
        let pending = try cancelled.begin(tag: "Work", roots: [scopedRoot])
        cancelled.cancel(pending.id)
        phases.append(cancelled.phase)
        for first in phases.indices {
            for second in phases.indices where second > first { #expect(phases[first] != phases[second]) }
        }
    }

    @Test func selectionUsesURLIdentityForEqualNamesAndRejectsUnknownURLs() throws {
        var state = ScopedTagResults()
        let request = try state.begin(tag: "Work", roots: [scopedRoot])
        state.succeed(scopedResult(urls: [scopedFirst, scopedSecond]), for: request.id)
        #expect(scopedFirst.lastPathComponent == scopedSecond.lastPathComponent)
        #expect(state.select([scopedSecond, scopedRoot], for: request.id) == true)
        #expect(state.selectedURLs == [scopedSecond])
        state.select([scopedFirst, scopedSecond], for: request.id)
        #expect(state.selectedURLs == [scopedFirst, scopedSecond])
        state.select([], for: request.id)
        #expect(state.selectedURLs.isEmpty)
    }

    @Test func replacementResetsSelectionEvenForSameTagRootsAndURLs() throws {
        var state = ScopedTagResults()
        let a = try state.begin(tag: "Work", roots: [scopedRoot])
        state.succeed(scopedResult(), for: a.id)
        state.select([scopedFirst], for: a.id)
        let b = try state.begin(tag: "Work", roots: [scopedRoot])
        #expect(b.id != a.id)
        #expect(state.result == nil)
        #expect(state.selectedURLs.isEmpty)
        #expect(state.select([scopedFirst], for: b.id) == false)
        state.succeed(scopedResult(), for: b.id)
        #expect(state.selectedURLs.isEmpty)
        #expect(state.select([scopedFirst], for: a.id) == false)
    }

    @Test func terminalSuccessAndFailureRejectRepeatedDeliveries() throws {
        for shouldFail in [false, true] {
            var state = ScopedTagResults()
            let request = try state.begin(tag: "Work", roots: [scopedRoot])
            if shouldFail { state.fail(ScopedResultFailure.denied, for: request.id) }
            else { state.succeed(scopedResult(), for: request.id) }
            let before = state
            #expect(state.succeed(scopedResult(urls: []), for: request.id) == false)
            #expect(state.fail(ScopedResultFailure.denied, for: request.id) == false)
            #expect(state.cancel(request.id) == false)
            #expect(state == before)
        }
    }

    @Test func cancellationErrorIsCancelledRatherThanFailed() throws {
        var state = ScopedTagResults()
        let request = try state.begin(tag: "Work", roots: [scopedRoot])
        #expect(state.fail(CancellationError(), for: request.id) == true)
        #expect(state.phase == .cancelled)
        #expect(state.result == nil)
        #expect(state.succeed(scopedResult(), for: request.id) == false)
    }

    @Test func failureRetainsRequestAndCanBeReplaced() throws {
        var state = ScopedTagResults()
        let a = try state.begin(tag: "Work", roots: [scopedRoot])
        #expect(state.fail(ScopedResultFailure.denied, for: a.id) == true)
        #expect(state.phase == .failed("Fixture access denied"))
        #expect(state.request == a)
        #expect(state.result == nil)
        let b = try state.begin(tag: " Work ", roots: [scopedRoot])
        #expect(state.phase == .loading)
        #expect(state.succeed(scopedResult(), for: b.id) == true)
    }
}
