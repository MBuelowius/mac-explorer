import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

extension AppKitWindowTests {
@Suite @MainActor
struct ScopedTagResultsViewTests {
    private static let roots = [URL(fileURLWithPath: "/selected/First Root", isDirectory: true),
                                URL(fileURLWithPath: "/selected/Second Root", isDirectory: true)]
    private static let urls = [URL(fileURLWithPath: "/selected/First Root/shared.txt", isDirectory: false),
                               URL(fileURLWithPath: "/selected/Second Root/shared.txt", isDirectory: false)]

    @MainActor private struct Fixture {
        let window: NSWindow
        let view: ScopedTagResultsView

        init(width: CGFloat = 560, height: CGFloat = 640) {
            _ = NSApplication.shared
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            view = ScopedTagResultsView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            window.contentView = view
        }

        func layout() {
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
        }

        func close() { window.close() }
    }

    private static func result(
        urls: [URL] = ScopedTagResultsViewTests.urls, completion: TagMetadataQuery.Completion = .finishedGathering,
        exclusions: [TagMetadataQuery.Exclusion: Int] = [:]
    ) -> TagMetadataQuery.Result {
        TagMetadataQuery.Result(urls: urls, completion: completion,
                              snapshotResultCount: completion == .candidateLimitReached ? 9 : 6,
                              duplicateURLCount: 1, candidateMetadataReadCount: 5,
                              unreadSnapshotCandidateCount: completion == .candidateLimitReached ? 3 : 0,
                              exclusions: exclusions)
    }

    private static func finished(_ result: TagMetadataQuery.Result) throws -> ScopedTagResults {
        var state = ScopedTagResults()
        let request = try state.begin(tag: " Work ", roots: roots)
        state.succeed(result, for: request.id)
        return state
    }

    @Test func rendersExactTagRootsRowsAndAccessibleURLIdentity() throws {
        let fixture = Fixture(); defer { fixture.close() }
        fixture.view.display(try Self.finished(Self.result()))
        fixture.layout()
        #expect(fixture.view.tagField.stringValue == "Tag:  Work ")
        #expect(fixture.view.rootsField.stringValue == "Selected folders:\n/selected/First Root\n/selected/Second Root")
        #expect(fixture.view.table.numberOfRows == 2)
        #expect(fixture.view.table.accessibilityRole() == .table)
        #expect(fixture.view.table.accessibilityLabel() == "Scoped tag results")
        for row in Self.urls.indices {
            let cell = try #require(fixture.view.table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
            #expect(cell.textField?.stringValue == "shared.txt")
            #expect(cell.accessibilityLabel() == "shared.txt")
            #expect(cell.accessibilityValue() as? String == Self.urls[row].path)
            #expect(cell.toolTip == Self.urls[row].path)
            #expect(cell.subviews.compactMap { $0 as? NSTextField }.map(\.stringValue).contains(Self.urls[row].path))
        }
        for field in [fixture.view.tagField, fixture.view.rootsField, fixture.view.statusField, fixture.view.coverageField] {
            #expect(field.accessibilityLabel()?.isEmpty == false)
            #expect(field.isSelectable)
        }
    }

    @Test func suppliedSelectionRendersAndNativeSelectionReportsURLsWithRequestIdentity() throws {
        let fixture = Fixture(); defer { fixture.close() }
        var state = try Self.finished(Self.result())
        let request = try #require(state.request)
        state.select([Self.urls[1]], for: request.id)
        var selections: [(ScopedTagResults.Request, Set<URL>)] = []
        fixture.view.selectionChanged = { selections.append(($0, $1)) }
        fixture.view.display(state)
        fixture.layout()
        #expect(selections.isEmpty)
        #expect(fixture.view.table.selectedRowIndexes == IndexSet(integer: 1))
        fixture.view.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        #expect(selections.last?.0 == request)
        #expect(selections.last?.1 == [Self.urls[0]])
        #expect(fixture.view.state.selectedURLs == [Self.urls[0]])
        fixture.view.table.selectAll(nil)
        #expect(fixture.view.state.selectedURLs == Set(Self.urls))
    }

    @Test func replacementClearsSelectedRowsAndLateSuppliedDeliveriesDoNotRestoreThem() throws {
        let fixture = Fixture(); defer { fixture.close() }
        var state = try Self.finished(Self.result())
        let a = try #require(state.request)
        state.select([Self.urls[1]], for: a.id)
        fixture.view.display(state)
        #expect(fixture.view.table.selectedRowIndexes == IndexSet(integer: 1))
        let b = try state.begin(tag: "Other", roots: Self.roots)
        fixture.view.display(state)
        #expect(fixture.view.table.numberOfRows == 0)
        #expect(fixture.view.table.selectedRowIndexes.isEmpty)
        let pending = state
        #expect(state.succeed(Self.result(), for: a.id) == false)
        #expect(state.fail(CocoaError(.fileReadNoPermission), for: a.id) == false)
        #expect(state == pending)
        fixture.view.display(state)
        #expect(fixture.view.statusField.stringValue == "Searching indexed items…")
        state.succeed(Self.result(), for: b.id)
        fixture.view.display(state)
        #expect(fixture.view.table.numberOfRows == 2)
        #expect(fixture.view.table.selectedRowIndexes.isEmpty)
    }

    @Test func everyStatusKeepsTheIndexLimitAndEmptyNeverClaimsNoMatchingFiles() throws {
        let fixture = Fixture(); defer { fixture.close() }
        var state = ScopedTagResults()
        var statuses: [String] = []
        func inspect() {
            fixture.view.display(state)
            statuses.append(fixture.view.statusField.stringValue)
            #expect(fixture.view.coverageField.stringValue.contains("Search covers indexed items in the selected folders"))
            #expect(fixture.view.coverageField.stringValue.contains("can omit matches"))
        }
        inspect()
        let loading = try state.begin(tag: "Work", roots: Self.roots)
        inspect()
        state.succeed(Self.result(), for: loading.id)
        inspect()
        let excluded = try state.begin(tag: "Work", roots: Self.roots)
        state.succeed(Self.result(exclusions: [.unavailableMetadata: 1]), for: excluded.id)
        inspect()
        #expect(fixture.view.coverageField.stringValue.contains("Partial results."))
        let capped = try state.begin(tag: "Work", roots: Self.roots)
        state.succeed(Self.result(completion: .candidateLimitReached), for: capped.id)
        inspect()
        #expect(fixture.view.coverageField.stringValue.contains("3 index entries were not checked."))
        #expect(!fixture.view.coverageField.stringValue.contains("snapshot memory"))
        let empty = try state.begin(tag: "Work", roots: Self.roots)
        state.succeed(Self.result(urls: []), for: empty.id)
        inspect()
        #expect(fixture.view.statusField.stringValue.contains("No matches among the indexed items checked."))
        #expect(fixture.view.table.numberOfRows == 0)
        let failed = try state.begin(tag: "Work", roots: Self.roots)
        state.fail(CocoaError(.fileReadNoPermission), for: failed.id)
        inspect()
        #expect(fixture.view.statusField.stringValue.hasPrefix("Search failed:"))
        #expect(fixture.view.statusField.textColor == .systemRed)
        let cancelled = try state.begin(tag: "Work", roots: Self.roots)
        state.cancel(cancelled.id)
        inspect()
        #expect(fixture.view.statusField.stringValue == "Search cancelled.")
        #expect(Set(statuses).count == statuses.count)
        #expect(state.succeed(Self.result(), for: cancelled.id) == false)
        fixture.view.display(state)
        #expect(fixture.view.table.numberOfRows == 0)
    }

    @Test func cappedAndExcludedEmptyResultsRetainTheirCompletionMeaning() throws {
        let fixture = Fixture(); defer { fixture.close() }
        for result in [Self.result(urls: [], completion: .candidateLimitReached),
                       Self.result(urls: [], exclusions: [.symbolicLink: 2])] {
            fixture.view.display(try Self.finished(result))
            #expect(fixture.view.statusField.stringValue.contains("No matches among the indexed items checked."))
            #expect(fixture.view.coverageField.stringValue.contains("Partial results."))
            #expect(fixture.view.statusField.stringValue.contains(result.completion == .candidateLimitReached
                ? "Search limit reached. Some indexed items were not checked." : "Search finished with excluded items."))
        }
    }

    @Test func displaysAllCountsAndExclusionReasonsFromSuppliedResult() throws {
        let fixture = Fixture(); defer { fixture.close() }
        let result = TagMetadataQuery.Result(
            urls: Self.urls, completion: .candidateLimitReached, snapshotResultCount: 50,
            duplicateURLCount: 3, candidateMetadataReadCount: 32, unreadSnapshotCandidateCount: 9,
            exclusions: [.missingResultURL: 1, .invalidResultURL: 2, .outsideRoots: 3, .ubiquitousItem: 4,
                         .nonlocalVolume: 5, .symbolicLink: 6, .unavailableMetadata: 7, .metadataReadFailed: 8]
        )
        fixture.view.display(try Self.finished(result))
        let coverage = try #require(fixture.view.coverageField.toolTip)
        #expect(coverage.contains("Matches: 2. Inspected candidates: 32. Snapshot results: 50. Duplicate URLs: 3. Known uninspected snapshot candidates: 9."))
        for text in ["missing result URL: 1", "invalid result URL: 2", "outside selected roots: 3",
                     "ubiquitous item: 4", "nonlocal volume: 5", "symbolic link: 6",
                     "unavailable metadata: 7", "metadata read failed: 8"] {
            #expect(coverage.contains(text))
        }
        #expect(fixture.view.state.result == result)
    }

    @Test func nativeKeyboardSelectionHasFocusAndNoOpenOrEditingAction() throws {
        let fixture = Fixture(); defer { fixture.close() }
        fixture.view.display(try Self.finished(Self.result()))
        fixture.layout()
        #expect(fixture.window.makeFirstResponder(fixture.view.table))
        #expect(fixture.window.firstResponder === fixture.view.table)
        #expect(fixture.view.table.focusRingType != .none)
        fixture.view.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let down = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                               timestamp: 0, windowNumber: fixture.window.windowNumber,
                                               context: nil, characters: "\u{F701}", charactersIgnoringModifiers: "\u{F701}",
                                               isARepeat: false, keyCode: 125))
        fixture.view.table.keyDown(with: down)
        #expect(fixture.view.table.selectedRowIndexes == IndexSet(integer: 1))
        #expect(fixture.view.state.selectedURLs == [Self.urls[1]])
        #expect(fixture.view.table.action == nil)
        #expect(fixture.view.table.doubleAction == nil)
        #expect(fixture.view.table.menu == nil)
        #expect(fixture.view.table.registeredDraggedTypes.isEmpty)
        #expect(fixture.view.table.tableColumns.allSatisfy { !$0.isEditable })
        #expect(!fixture.view.table.allowsColumnReordering)
    }

    @Test func longTextWrapsAndRemainsScrollableAtNarrowAndWideNativeSizes() throws {
        let fixture = Fixture(); defer { fixture.close() }
        let rootPath = "/selected/" + String(repeating: "selected-root/", count: 18)
        let path = rootPath + String(repeating: "long-folder-name/", count: 14) + "shared.txt"
        let url = URL(fileURLWithPath: path, isDirectory: false)
        var state = ScopedTagResults()
        let request = try state.begin(tag: String(repeating: "ExactTag", count: 14),
                                      roots: [URL(fileURLWithPath: rootPath, isDirectory: true)])
        state.succeed(Self.result(urls: [url]), for: request.id)
        fixture.view.display(state)
        var rowHeights: [CGFloat] = []
        for width in [CGFloat(280), 760, 360] {
            fixture.window.setContentSize(NSSize(width: width, height: 380))
            fixture.layout()
            let fields = [fixture.view.tagField, fixture.view.rootsField, fixture.view.statusField, fixture.view.coverageField]
            for field in fields {
                let cell = try #require(field.cell)
                let needed = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: field.bounds.width, height: 100_000))
                #expect(field.frame.height >= ceil(needed.height))
                #expect(field.frame.minX >= 0)
                #expect(field.frame.maxX <= fixture.view.scroll.contentSize.width + 1)
                #expect(field.maximumNumberOfLines == 0)
                #expect(field.lineBreakMode == (field === fixture.view.statusField || field === fixture.view.coverageField
                    ? .byWordWrapping : .byCharWrapping))
                #expect(!field.isHidden)
            }
            for index in 1..<fields.count { #expect(fields[index].frame.minY >= fields[index - 1].frame.maxY) }
            #expect(fixture.view.table.frame.minY >= fixture.view.coverageField.frame.maxY)
            let document = try #require(fixture.view.scroll.documentView)
            #expect(document.frame.height >= fixture.view.table.frame.maxY)
            // AppKit sizes realized cells after their row enters the clip view.
            fixture.view.table.scrollRowToVisible(0)
            fixture.view.table.layoutSubtreeIfNeeded()
            let cell = try #require(fixture.view.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView)
            cell.layoutSubtreeIfNeeded()
            for field in cell.subviews.compactMap({ $0 as? NSTextField }) {
                let needed = try #require(field.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: field.bounds.width, height: 100_000))
                #expect(field.frame.height >= ceil(needed.height))
                #expect(field.frame.maxY <= cell.bounds.height + 1)
            }
            #expect(cell.accessibilityValue() as? String == path)
            rowHeights.append(fixture.view.table.rect(ofRow: 0).height)
            fixture.view.table.scrollRowToVisible(0)
            let rowInDocument = fixture.view.table.convert(fixture.view.table.rect(ofRow: 0), to: document)
            #expect(rowInDocument.intersects(fixture.view.scroll.contentView.bounds))
        }
        #expect(rowHeights[0] > rowHeights[1])
        #expect(rowHeights[2] > rowHeights[1])
        let failed = try state.begin(tag: "Work", roots: Self.roots)
        let message = String(repeating: "Fixture permission failure with a long root path. ", count: 20)
        state.fail(NSError(domain: "ScopedTagFixture", code: 1, userInfo: [NSLocalizedDescriptionKey: message]), for: failed.id)
        fixture.view.display(state)
        fixture.window.setContentSize(NSSize(width: 280, height: 380))
        fixture.layout()
        let status = fixture.view.statusField
        let needed = try #require(status.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: status.bounds.width, height: 100_000))
        #expect(status.frame.height >= ceil(needed.height))
        #expect(status.stringValue == "Search failed: " + message)
        #expect(fixture.view.table.numberOfRows == 0)
        #expect(fixture.view.coverageField.frame.minY >= status.frame.maxY)
    }
}
}
