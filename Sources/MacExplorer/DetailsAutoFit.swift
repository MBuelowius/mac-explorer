import Foundation

@MainActor
public protocol DetailsAutoFitClock {
    func schedule(after delay: Duration, action: @escaping @MainActor () -> Void) -> @MainActor () -> Void
}

@MainActor
public struct ContinuousDetailsAutoFitClock: DetailsAutoFitClock {
    public init() {}

    public func schedule(after delay: Duration, action: @escaping @MainActor () -> Void) -> @MainActor () -> Void {
        let deadline = ContinuousClock.now.advanced(by: delay)
        let task = Task { @MainActor in
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch is CancellationError { return }
            catch { preconditionFailure("Details fit clock failed: \(error)") }
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }
}

/// Files' trailing 250 ms policy, with revocation even if a clock delivers a cancelled callback.
@MainActor
public final class DetailsAutoFit {
    private let clock: any DetailsAutoFitClock
    private var cancelWait: (@MainActor () -> Void)?
    private var action: (@MainActor () -> Void)?
    private var identity = UUID()
    public var isPending: Bool { action != nil }

    public init(clock: any DetailsAutoFitClock = ContinuousDetailsAutoFitClock()) {
        self.clock = clock
    }

    public func schedule(_ action: @escaping @MainActor () -> Void) {
        cancel()
        self.action = action
        let token = identity
        cancelWait = clock.schedule(after: .milliseconds(250)) { [weak self] in
            guard let self, self.identity == token else { return }
            let fire = self.action
            self.action = nil
            self.cancelWait = nil
            fire?()
        }
    }

    public func cancel() {
        identity = UUID()
        action = nil
        cancelWait?()
        cancelWait = nil
    }

    isolated deinit { cancelWait?() }
}
