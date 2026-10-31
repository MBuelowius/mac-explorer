import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class NativeTabMovementFixture {
    let details: DetailsWidthFixture
    var application: ExplorerApp { details.application }
    private var owned: [ExplorerWindow] = []
    private var windows: [NSWindow] = []
    private var contents: [NSView?] = []
    private var browsers: [FileBrowser] = []
    private var saved: [SavedTab] = []
    private var tasks: [Task<Void, Never>] = []
    private var queries: [Task<TagMetadataQuery.Result, any Error>] = []

    init() throws {
        let policy = TagMetadataReadPolicy(
            location: { _ in throw TagMutationFailure.unavailableMetadata },
            physicalURL: { _ in throw TagMutationFailure.unavailableMetadata },
            tagNames: { _ in throw TagMutationFailure.unavailableMetadata })
        let io = TagMutationIO(
            open: { _ in throw TagMutationFailure.unavailableMetadata },
            close: { _ in Issue.record("Unexpected tag descriptor in Home-only movement fixture.") },
            status: { _ in throw TagMutationFailure.unavailableMetadata },
            pathStatus: { _ in throw TagMutationFailure.unavailableMetadata },
            read: { _ in throw TagMutationFailure.unavailableMetadata },
            write: { _, _, _ in throw TagMutationFailure.unavailableMetadata })
        details = try DetailsWidthFixture(tagEngine: TagMutationEngine(policy: policy, io: io, recognizedRoots: []))
        application.windowFactory = { [unowned self] tab in
            let controller = details.window(saved: tab,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                readDirectory: { _, _, _ in
                    Issue.record("Home-only movement fixture requested a directory listing.")
                    throw CancellationError()
                }, gitReader: { _ in nil })
            controller.window!.animationBehavior = .none
            owned.append(controller)
            windows.append(controller.window!)
            contents.append(controller.window!.contentView)
            browsers.append(controller.browser)
            saved.append(controller.saved)
            // The shared fixture retains cleanup ownership; restoreSession owns app insertion.
            captureWork(controller)
            application.controllers.removeAll { $0 === controller }
            return controller
        }
    }

    func restore(_ groups: [UUID]) -> [ExplorerWindow] {
        application.restoreSession(groups.enumerated().map { index, group in
            var options = BrowseOptions()
            options.showHidden = index.isMultiple(of: 2)
            options.ascending = !index.isMultiple(of: 2)
            return SavedTab(path: nil, options: options, icons: false, group: group,
                            viewMode: "details", iconSize: Double(48 + index * 8))
        })
        return application.controllers
    }

    func captureWork(_ controller: ExplorerWindow) {
        #expect(controller.history.location == .home)
        #expect(controller.companion == nil)
        #expect(controller.address.folderTasks.isEmpty)
        tasks += [controller.listingTask, controller.gitTask, controller.browser.detailsFitTask,
                  controller.browser.automaticDetailsFitTask, controller.scopedTagSearch.deliveryTask].compactMap { $0 }
        tasks += Array(controller.address.folderTasks.values)
        if let query = controller.scopedTagSearch.queryTask { queries.append(query) }
    }

    func expectRetainedContent() {
        #expect(application.controllers.count == owned.count)
        for (index, controller) in owned.enumerated() {
            #expect(application.controllers.contains { $0 === controller })
            #expect(!controller.isClosed)
            #expect(controller.window === windows[index])
            #expect(controller.window!.contentView === contents[index])
            #expect(controller.browser === browsers[index])
            #expect(controller.saved.options == saved[index].options)
            #expect(controller.saved.iconSize == saved[index].iconSize)
            #expect(controller.saved.viewMode == saved[index].viewMode)
            #expect(controller.saved.icons == saved[index].icons)
            #expect(controller.history.location == .home)
            #expect(controller.companion == nil)
        }
    }

    func expectSelection(_ selected: [UUID: UUID], active: UUID) {
        #expect(application.selectedTabs == selected)
        #expect(application.activeTabID == active)
        // Logical flags deliberately bypass immediate key/main-window and OS focus state.
        let tabs = application.sessionTabs(keyWindow: nil, mainWindow: nil)
        #expect(tabs.count == application.controllers.count)
        for (controller, tab) in zip(application.controllers, tabs) {
            #expect(tab.group == controller.group)
            #expect(tab.isSelected == (selected[controller.group] == controller.id))
            #expect(tab.isActive == (active == controller.id))
            #expect(controller.window!.isVisible == (selected[controller.group] == controller.id))
            #expect(tab.options == controller.saved.options)
            #expect(tab.iconSize == controller.saved.iconSize)
        }
    }

    func cleanup() async {
        for controller in owned { captureWork(controller) }
        for task in tasks { task.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { await task.value }
        for query in queries { _ = await query.result }
        // DetailsWidthFixture drains tag preparation and Git details before restoring globals/root.
        await details.cleanup()
    }
}

private struct NativeTabMovementState: Equatable {
    let ids: [UUID]
    let groups: [UUID]
    let visible: [Bool]
    let selected: [UUID: UUID]
    let active: UUID?
    let session: Data
    let persisted: Data?

    @MainActor init(_ application: ExplorerApp) throws {
        ids = application.controllers.map(\.id)
        groups = application.controllers.map(\.group)
        visible = application.controllers.map { $0.window!.isVisible }
        selected = application.selectedTabs
        active = application.activeTabID
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        session = try encoder.encode(application.sessionTabs(keyWindow: nil, mainWindow: nil))
        persisted = UserDefaults.standard.data(forKey: "tabs")
    }
}

@MainActor
private func withNativeTabMovementFixture(_ body: @MainActor (NativeTabMovementFixture) throws -> Void) async throws {
    let fixture = try NativeTabMovementFixture()
    do { try body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct NativeTabGroupMovementTests {
    @Test(arguments: [true, false])
    func crossGroupMoveInsertsOrAppendsWithoutReplacingContent(_ insert: Bool) async throws {
        try await withNativeTabMovementFixture { fixture in
            let source = UUID(), destination = UUID(), unrelated = UUID()
            let tabs = fixture.restore([source, unrelated, destination, source, unrelated, destination])
            let app = fixture.application
            app.selectWindow(tabs[1].window!)
            app.selectWindow(tabs[0].window!)
            #expect(app.moveTab(tabs[0].id, into: destination, before: insert ? tabs[2].id : nil))
            let order = insert ? [1, 0, 2, 3, 4, 5] : [1, 2, 3, 4, 5, 0]
            #expect(app.controllers.map(\.id) == order.map { tabs[$0].id })
            #expect(tabs.map(\.group) == [destination, unrelated, destination, source, unrelated, destination])
            fixture.expectRetainedContent()
            fixture.expectSelection([source: tabs[3].id, destination: tabs[0].id, unrelated: tabs[1].id], active: tabs[0].id)
        }
    }

    @Test func sameGroupReorderSelectsHiddenSourceAndPreservesOtherGroup() async throws {
        try await withNativeTabMovementFixture { fixture in
            let group = UUID(), unrelated = UUID()
            let tabs = fixture.restore([group, unrelated, group, unrelated, group])
            let app = fixture.application
            app.selectWindow(tabs[1].window!)
            app.selectWindow(tabs[2].window!)
            #expect(!tabs[0].window!.isVisible)
            #expect(app.moveTab(tabs[0].id, into: group, before: tabs[4].id))
            #expect(app.controllers.map(\.id) == [1, 2, 3, 0, 4].map { tabs[$0].id })
            #expect(tabs.map(\.group) == [group, unrelated, group, unrelated, group])
            fixture.expectRetainedContent()
            fixture.expectSelection([group: tabs[0].id, unrelated: tabs[1].id], active: tabs[0].id)
        }
    }

    @Test(arguments: ["staleSource", "selfTarget", "wrongGroupTarget"])
    func rejectedMovePreservesWindowAndSessionState(_ rejection: String) async throws {
        try await withNativeTabMovementFixture { fixture in
            let source = UUID(), destination = UUID(), unrelated = UUID()
            let tabs = fixture.restore([source, destination, source, unrelated])
            let app = fixture.application
            app.selectWindow(tabs[0].window!)
            // Seed real encoded session data without invoking application launch/discovery.
            UserDefaults.standard.set(try JSONEncoder().encode(app.sessionTabs(keyWindow: nil, mainWindow: nil)), forKey: "tabs")
            let before = try NativeTabMovementState(app)
            let id = rejection == "staleSource" ? UUID() : tabs[0].id
            let target = rejection == "selfTarget" ? tabs[0].id
                : rejection == "wrongGroupTarget" ? tabs[3].id : tabs[1].id
            #expect(!app.moveTab(id, into: destination, before: target))
            #expect(try NativeTabMovementState(app) == before)
            fixture.expectRetainedContent()
        }
    }

    @Test(arguments: [true, false])
    func detachRetainsWindowAndOnlySplitsMultiTabGroup(_ multiple: Bool) async throws {
        try await withNativeTabMovementFixture { fixture in
            let group = UUID(), unrelated = UUID()
            let tabs = fixture.restore(multiple ? [group, group, unrelated, unrelated] : [group, unrelated, unrelated])
            let app = fixture.application
            let unrelatedTabs = tabs.filter { $0.group == unrelated }
            app.selectWindow(unrelatedTabs[0].window!)
            app.selectWindow(tabs[0].window!)
            app.detach(tabs[0].id)
            let detachedGroup = tabs[0].group
            #expect((detachedGroup != group) == multiple)
            #expect(detachedGroup != unrelated)
            #expect(app.controllers.map(\.id) == (multiple ? [1, 2, 3, 0].map { tabs[$0].id } : tabs.map(\.id)))
            #expect(unrelatedTabs.map(\.group) == [unrelated, unrelated])
            var selected = [detachedGroup: tabs[0].id, unrelated: unrelatedTabs[0].id]
            if multiple {
                #expect(tabs[1].group == group)
                selected[group] = tabs[1].id
            }
            fixture.expectRetainedContent()
            fixture.expectSelection(selected, active: tabs[0].id)
        }
    }
}
}
