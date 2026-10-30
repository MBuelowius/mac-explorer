import Foundation

/// Supplied-result state only. The caller owns query validation, lifetime and cancellation.
public struct ScopedTagResults: Equatable, Sendable {
    public enum ValidationError: Error, Equatable, Sendable {
        case emptyTag
        case emptyRoots
        case invalidRoot(URL)
    }

    public struct Request: Equatable, Sendable {
        public let id: UUID
        public let tag: String
        public let roots: [URL]

        fileprivate init(tag: String, roots: [URL]) {
            id = UUID()
            self.tag = tag
            self.roots = roots
        }
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case loading
        case finished(TagMetadataQuery.Result)
        case failed(String)
        case cancelled
    }

    public private(set) var request: Request?
    public private(set) var phase: Phase = .idle
    public private(set) var selectedURLs: Set<URL> = []

    public init() {}

    public var result: TagMetadataQuery.Result? {
        if case .finished(let result) = phase { return result }
        return nil
    }

    /// Checks URL syntax without normalization, filesystem access or locality guarantees.
    /// Physical directory/locality validation remains the query's read-policy responsibility.
    @discardableResult
    public mutating func begin(tag: String, roots: [URL]) throws -> Request {
        guard !tag.isEmpty else { throw ValidationError.emptyTag }
        guard !roots.isEmpty else { throw ValidationError.emptyRoots }
        for root in roots {
            guard root.isFileURL, root.path.hasPrefix("/"),
                  !root.path(percentEncoded: false).contains("\0"),
                  root.host == nil || root.host == "" || root.host == "localhost",
                  root.user == nil, root.password == nil, root.port == nil,
                  root.query == nil, root.fragment == nil else {
                throw ValidationError.invalidRoot(root)
            }
        }
        let request = Request(tag: tag, roots: roots)
        self.request = request
        phase = .loading
        selectedURLs = []
        return request
    }

    @discardableResult
    public mutating func succeed(_ result: TagMetadataQuery.Result, for id: UUID) -> Bool {
        guard request?.id == id, phase == .loading else { return false }
        phase = .finished(result)
        return true
    }

    @discardableResult
    public mutating func fail(_ error: any Error, for id: UUID) -> Bool {
        guard request?.id == id, phase == .loading else { return false }
        phase = error is CancellationError ? .cancelled : .failed(error.localizedDescription)
        return true
    }

    /// Invalidates deliveries; it does not cancel an external query or its task.
    @discardableResult
    public mutating func cancel(_ id: UUID) -> Bool {
        guard request?.id == id, phase == .loading else { return false }
        phase = .cancelled
        selectedURLs = []
        return true
    }

    @discardableResult
    public mutating func select(_ urls: Set<URL>, for id: UUID) -> Bool {
        guard request?.id == id, let result else { return false }
        selectedURLs = urls.intersection(result.urls)
        return true
    }
}
