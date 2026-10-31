import AppKit
import ExplorerCore

@MainActor
private final class ScopedTagButton: NSButton {
    var activate: (() -> Void)?
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { activate?() }
        return accepted
    }
    override func mouseDown(with event: NSEvent) {
        activate?()
        super.mouseDown(with: event)
    }
}

@MainActor
final class ScopedTagSearchController: NSViewController {
    typealias QueryFactory = @MainActor () -> TagMetadataQuery
    typealias DirectoryPicker = @MainActor (NSWindow, @escaping @MainActor ([URL]?) -> Void) -> Void

    static func pickDirectories(in window: NSWindow, completion: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Find in Folders"
        panel.beginSheetModal(for: window) { response in
            completion(response == .OK ? panel.urls : nil)
        }
    }

    let resultsView = ScopedTagResultsView(frame: .zero)
    private let refreshControl = ScopedTagButton(title: "Refresh", target: nil, action: nil)
    private let cancelControl = ScopedTagButton(title: "Cancel", target: nil, action: nil)
    private let revealControl = ScopedTagButton(title: "Reveal in Folder", target: nil, action: nil)
    var refreshButton: NSButton { refreshControl }
    var cancelButton: NSButton { cancelControl }
    var revealButton: NSButton { revealControl }
    private let queryFactory: QueryFactory
    private(set) var state = ScopedTagResults()
    private(set) var location: ScopedTagLocation?
    private(set) var queryOwner: TagMetadataQuery?
    private(set) var queryTask: Task<TagMetadataQuery.Result, any Error>?
    private(set) var deliveryTask: Task<Void, Never>?
    var activate: (() -> Void)?
    var refresh: (() -> Void)?
    var isCurrentRoute: ((ScopedTagLocation) -> Bool)?
    var isCurrentPane: (() -> Bool)?
    var finderDispatch: ([URL]) -> Void

    init(queryFactory: @escaping QueryFactory = { TagMetadataQuery() },
         finderDispatch: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) }) {
        self.queryFactory = queryFactory
        self.finderDispatch = finderDispatch
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic scoped tag search") }

    isolated deinit {
        queryOwner?.cancel()
        queryTask?.cancel()
        deliveryTask?.cancel()
    }

    override func loadView() {
        let surface = ScopedTagActivationView()
        surface.activate = { [weak self] in self?.activateCurrentRoute() }
        view = surface
        resultsView.activate = { [weak self] in self?.activateCurrentRoute() }
        for button in [refreshControl, cancelControl, revealControl] {
            button.activate = { [weak self] in self?.activateCurrentRoute() }
            button.bezelStyle = .push
            button.target = self
        }
        refreshButton.action = #selector(refreshSearch)
        cancelButton.action = #selector(cancelSearch)
        revealButton.action = #selector(revealSelection)
        let limits = ScopedTagActivationTextField(wrappingLabelWithString: "Checks at most 5,000 indexed candidates; retains at most 10,000 raw index entries per search.")
        limits.activate = { [weak self] in self?.activateCurrentRoute() }
        limits.toolTip = "Retained raw entries can include duplicates or missing URLs. Candidates are sorted and deduplicated within that retained prefix before inspection."
        limits.font = .systemFont(ofSize: 11)
        limits.textColor = .secondaryLabelColor
        let actions = NSStackView(views: [refreshButton, cancelButton, revealButton])
        actions.spacing = 8
        let stack = NSStackView(views: [actions, limits, resultsView])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            limits.widthAnchor.constraint(equalTo: stack.widthAnchor),
            resultsView.widthAnchor.constraint(equalTo: stack.widthAnchor)
        ])
        resultsView.selectionChanged = { [weak self] request, urls in
            guard let self, let location = self.location, self.isCurrentRoute?(location) == true,
                  self.state.select(urls, for: request.id) else { return }
            self.activate?()
            self.display()
        }
        display()
    }

    private func activateCurrentRoute() {
        guard let location, isCurrentRoute?(location) == true else { return }
        activate?()
    }

    func start(_ location: ScopedTagLocation) {
        stop()
        self.location = location
        do {
            let request = try state.begin(tag: location.tag, roots: location.roots)
            let owner = queryFactory()
            queryOwner = owner
            let task = try owner.start(namedTag: location.tag, in: location.roots,
                                       maximumCandidateReads: 5_000, maximumSnapshotEntries: 10_000,
                                       gatheringDuration: .seconds(15))
            queryTask = task
            deliveryTask = Task { [weak self] in
                do {
                    let result = try await task.value
                    guard !Task.isCancelled, let self, self.location == location,
                          self.isCurrentRoute?(location) == true,
                          self.state.succeed(result, for: request.id) else { return }
                    self.display()
                } catch {
                    guard !Task.isCancelled, let self, self.location == location,
                          self.isCurrentRoute?(location) == true,
                          self.state.fail(Self.explained(error), for: request.id) else { return }
                    self.display()
                }
            }
        } catch {
            if let request = state.request { state.fail(Self.explained(error), for: request.id) }
        }
        loadViewIfNeeded()
        display()
    }

    func stop() {
        queryOwner?.cancel()
        queryTask?.cancel()
        deliveryTask?.cancel()
        queryOwner = nil
        queryTask = nil
        deliveryTask = nil
        location = nil
        // cancel(id) leaves a finished result and its selection intact.
        state = ScopedTagResults()
        if isViewLoaded { display() }
    }

    func unavailable(_ location: ScopedTagLocation, reason: String) {
        stop()
        self.location = location
        do {
            let request = try state.begin(tag: location.tag, roots: location.roots)
            state.fail(NSError(domain: "ScopedTagSearch", code: 1, userInfo: [NSLocalizedDescriptionKey: reason]), for: request.id)
        } catch { preconditionFailure("Validated scope became invalid: \(error)") }
        loadViewIfNeeded()
        display()
    }

    private func display() {
        resultsView.display(state)
        cancelButton.isHidden = state.phase != .loading
        cancelButton.isEnabled = state.phase == .loading
        refreshButton.isEnabled = location != nil
        revealButton.isEnabled = state.selectedURLs.count == 1 && state.result != nil
    }

    private static func explained(_ error: any Error) -> any Error {
        guard let failure = error as? TagMetadataQuery.Failure else { return error }
        let reason: String
        switch failure {
        case .invalidRoot(let url): reason = "The selected root is not a supported local directory: \(url.path)"
        case .nonlocalRoot(let url): reason = "The selected root is on a nonlocal volume: \(url.path)"
        case .ubiquitousRoot(let url): reason = "The selected root is recognized as an iCloud location: \(url.path)"
        case .unavailableRootMetadata(let url): reason = "The selected root’s local metadata or physical path could not be validated: \(url.path)"
        case .startFailed: reason = "The indexed search could not start for the selected folders."
        case .emptyRoots: reason = "Select at least one search folder."
        case .invalidCandidateLimit: reason = "The candidate inspection limit must be positive."
        case .invalidGatheringDuration: reason = "The gathering time limit must be positive."
        case .emptyTagName: reason = "Choose a named tag."
        case .alreadyUsed: reason = "This search request has already been used. Refresh to start a new request."
        }
        return NSError(domain: "ScopedTagSearch", code: 1, userInfo: [NSLocalizedDescriptionKey: reason])
    }

    @objc func refreshSearch() {
        guard let location, isCurrentRoute?(location) == true else { return }
        activate?()
        refresh?()
    }

    @objc func cancelSearch() {
        guard let location, isCurrentRoute?(location) == true, let request = state.request,
              state.phase == .loading else { return }
        activate?()
        queryOwner?.cancel()
        queryTask?.cancel()
        deliveryTask?.cancel()
        queryOwner = nil
        queryTask = nil
        deliveryTask = nil
        state.cancel(request.id)
        display()
    }

    @objc func revealSelection() {
        guard let location, let request = state.request, isCurrentRoute?(location) == true else { return }
        activate?()
        guard isCurrentPane?() == true, isCurrentRoute?(location) == true,
              state.request?.id == request.id, state.selectedURLs.count == 1,
              let url = state.selectedURLs.first, state.result?.urls.contains(url) == true else { return }
        // Finder owns subsequent filesystem activity; this is a handoff, not a new physical authorization.
        finderDispatch([url])
    }
}
