import AppKit
import ExplorerCore

@MainActor
protocol CutClipboardContents {
    var changeCount: Int { get }
    var fileURLs: [URL] { get }
    func replaceFileURLs(_ urls: [URL], ifUnchanged changeCount: Int) -> Int?
}

@MainActor
private struct CutPasteboardContents: CutClipboardContents {
    let pasteboard: NSPasteboard

    var changeCount: Int { pasteboard.changeCount }
    var fileURLs: [URL] {
        pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    func replaceFileURLs(_ urls: [URL], ifUnchanged changeCount: Int) -> Int? {
        guard pasteboard.changeCount == changeCount else { return nil }
        let clearedCount = pasteboard.clearContents()
        guard pasteboard.changeCount == clearedCount else { return nil }
        guard urls.isEmpty || pasteboard.writeObjects(urls.map { $0 as NSURL }) else { return nil }
        guard pasteboard.changeCount == clearedCount else { return nil }
        return clearedCount
    }
}

@MainActor
final class CutClipboard {
    struct Session: Equatable {
        let id: UUID
        let urls: [URL]
        let changeCount: Int
    }

    struct Paste {
        let urls: [URL]
        let mode: TransferMode
        let changeCount: Int
        let session: Session?
    }

    enum WriteError: LocalizedError {
        case rejected
        var errorDescription: String? { "The clipboard could not be updated. Cut ownership has been released." }
    }

    private let contents: any CutClipboardContents
    private var session: Session?
    private struct Observer {
        weak var owner: AnyObject?
        let changed: ([URL]) -> Void
    }
    private var observers: [UUID: Observer] = [:]
    private var deliveredURLs: [URL] = []
    private var deliveringSources = false

    func observeSources(owner: AnyObject, changed: @escaping ([URL]) -> Void) -> UUID {
        reconcile()
        let id = UUID()
        observers[id] = Observer(owner: owner, changed: changed)
        changed(session?.urls ?? [])
        return id
    }

    func removeSourceObserver(_ id: UUID) { observers[id] = nil }

    private func deliverSources() {
        guard !deliveringSources else { return }
        deliveringSources = true
        defer { deliveringSources = false }
        observers = observers.filter { $0.value.owner != nil }
        while deliveredURLs != (session?.urls ?? []) {
            let urls = session?.urls ?? []
            deliveredURLs = urls
            for (id, observer) in Array(observers) where observer.owner != nil {
                // A callback may replace Cut state; resume delivery with that newer snapshot.
                guard urls == (session?.urls ?? []) else { break }
                if observers[id] != nil { observer.changed(urls) }
            }
        }
    }

    init(pasteboard: NSPasteboard) {
        contents = CutPasteboardContents(pasteboard: pasteboard)
    }

    init(contents: any CutClipboardContents) {
        self.contents = contents
    }

    var ownedSourceURLs: [URL] {
        reconcile()
        return session?.urls ?? []
    }

    var ownedChangeCount: Int? {
        reconcile()
        return session?.changeCount
    }

    func reconcile() {
        defer { deliverSources() }
        if let session, session.changeCount != contents.changeCount { self.session = nil }
    }

    func write(_ urls: [URL], cut: Bool) throws {
        defer { deliverSources() }
        guard !urls.isEmpty else { return }
        session = nil
        let count = contents.changeCount
        guard let writtenCount = contents.replaceFileURLs(urls, ifUnchanged: count) else { throw WriteError.rejected }
        if cut { session = Session(id: UUID(), urls: urls, changeCount: writtenCount) }
        reconcile()
    }

    func capturePaste(forceMove: Bool = false) -> Paste? {
        defer { deliverSources() }
        reconcile()
        let count = contents.changeCount
        let urls = contents.fileURLs
        guard !urls.isEmpty, contents.changeCount == count else { reconcile(); return nil }
        if let session, session.urls != urls { self.session = nil }
        return Paste(urls: urls, mode: forceMove || session != nil ? .move : .copy,
                     changeCount: count, session: session)
    }

    func isCurrent(_ paste: Paste) -> Bool {
        reconcile()
        return paste.changeCount == contents.changeCount && paste.session == session
    }

    func complete(_ paste: Paste, items: [OperationItem]) throws {
        defer { deliverSources() }
        guard paste.mode == .move, let captured = paste.session, isCurrent(paste) else { return }
        let completed = Set(items.filter { $0.outcome == .completed }.map(\.source))
        let remaining = captured.urls.filter { !completed.contains($0) }
        guard remaining != captured.urls else { return }
        // Recheck after deriving outcomes, immediately before touching the shared clipboard.
        guard isCurrent(paste) else { return }
        guard let count = contents.replaceFileURLs(remaining, ifUnchanged: captured.changeCount) else {
            session = nil
            throw WriteError.rejected
        }
        session = remaining.isEmpty ? nil : Session(id: UUID(), urls: remaining, changeCount: count)
        reconcile()
    }
}
