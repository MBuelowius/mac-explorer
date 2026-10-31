import Foundation
import Testing
@testable import ExplorerCore

@Test func gitInspectionCancelledBeforeEntryStartsNoCommands() async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let start = GitInspectionBarrier()
    let script = GitInspectionScript { _, _ in ControlledGitChild() }
    let repository = GitRepository(makeProcess: script.make)
    let task = Task {
        try await start.wait()
        return try await repository.inspect(fixture.root)
    }
    task.cancel()
    start.open()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(script.arguments.isEmpty)
}

@Test func gitInspectionCancellationBeforeHandlerRegistrationNeverLaunches() async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let child = ControlledGitChild()
    let script = GitInspectionScript { _, _ in
        withUnsafeCurrentTask { $0?.cancel() }
        return child
    }
    let repository = GitRepository(makeProcess: script.make)
    let task = Task { try await repository.inspect(fixture.root) }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(script.arguments.count == 1)
    #expect(!child.launched.isOpen)
    #expect(!child.collecting.isOpen)
    #expect(child.terminations == 0)
}

@Test(arguments: [true, false])
func gitInspectionCancellationDrainsBeforeReturningAndStartsNoNextCommand(duringLaunch: Bool) async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let launch = GitInspectionBarrier()
    let drain = GitInspectionBarrier()
    let child = ControlledGitChild(launchGate: duringLaunch ? launch : nil, collectionGate: drain,
                                   output: GitInspectionOutput(data: Data(repeating: 120, count: 262_144), status: 143))
    defer { launch.open(); drain.open() }
    let script = GitInspectionScript { _, _ in child }
    let repository = GitRepository(makeProcess: script.make)
    let returned = GitInspectionBarrier()
    let task = Task {
        defer { returned.open() }
        return try await repository.inspect(fixture.root)
    }
    defer { task.cancel() }
    if duringLaunch { try await child.launched.wait() }
    else { try await child.collecting.wait() }
    task.cancel()
    if duringLaunch {
        #expect(child.terminations == 0)
        launch.open()
        try await child.collecting.wait()
    }
    #expect(child.terminations == 1)
    #expect(!returned.isOpen)
    #expect(!child.reaped.isOpen)
    drain.open()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(child.reaped.isOpen)
    #expect(script.arguments.count == 1)
}

@Test(arguments: [true, false])
func gitInspectionCancellationWinsOverLaunchAndCollectionErrors(failLaunch: Bool) async throws {
    let gate = GitInspectionBarrier()
    let child = ControlledGitChild(launchGate: failLaunch ? gate : nil,
                                   collectionGate: failLaunch ? nil : gate,
                                   launchFails: failLaunch, collectionFails: !failLaunch)
    defer { gate.open() }
    let command = GitInspectionCommand(process: child)
    let task = Task { try await command.output() }
    defer { task.cancel() }
    if failLaunch { try await child.launched.wait() }
    else { try await child.collecting.wait() }
    task.cancel()
    gate.open()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(child.terminations == (failLaunch ? 0 : 1))
    #expect(child.collecting.isOpen == !failLaunch)
    #expect(child.reaped.isOpen == !failLaunch)
}

@Test(arguments: [true, false])
func gitInspectionUncancelledLifecycleErrorsRemainErrors(failLaunch: Bool) async {
    let child = ControlledGitChild(launchFails: failLaunch, collectionFails: !failLaunch)
    await #expect(throws: GitInspectionTestError.self) {
        try await GitInspectionCommand(process: child).output()
    }
    #expect(child.terminations == 0)
}

@Test func gitInspectionOverlappingCallsKeepCancellationWithTheirOwnChild() async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let firstDrain = GitInspectionBarrier(), secondDrain = GitInspectionBarrier()
    let first = ControlledGitChild(collectionGate: firstDrain, output: fixture.rootOutput)
    let second = ControlledGitChild(collectionGate: secondDrain, output: fixture.rootOutput)
    defer { firstDrain.open(); secondDrain.open() }
    let script = GitInspectionScript { index, arguments in
        if index == 0 { return first }
        if index == 1 { return second }
        return fixture.response(to: arguments)
    }
    let repository = GitRepository(makeProcess: script.make)
    let a = Task { try await repository.inspect(fixture.root) }
    defer { a.cancel() }
    try await first.collecting.wait()
    let b = Task { try await repository.inspect(fixture.root) }
    defer { b.cancel() }
    try await second.collecting.wait()
    a.cancel()
    #expect(first.terminations == 1)
    #expect(second.terminations == 0)
    firstDrain.open()
    await #expect(throws: CancellationError.self) { try await a.value }
    a.cancel()
    #expect(second.terminations == 0)
    secondDrain.open()
    #expect(try await b.value?.branch == "main")
    #expect(second.terminations == 0)
    #expect(script.arguments.count == 6)
}

@Test func gitInspectionKeepsArgumentsUnbornHeadAndUnicodeRenameSemantics() async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let script = GitInspectionScript { _, arguments in fixture.response(to: arguments) }
    let snapshot = try #require(await GitRepository(makeProcess: script.make).inspect(fixture.root))
    #expect(snapshot.root == fixture.root)
    #expect(snapshot.metadata == fixture.root.appendingPathComponent(".git"))
    #expect(snapshot.branch == "main")
    #expect(snapshot.author == nil)
    #expect(snapshot.message == nil)
    #expect(snapshot.committed == nil)
    #expect(snapshot.itemStatus(for: fixture.root.appendingPathComponent("Prüfung 日本語.txt")).title == "Renamed, staged")
    #expect(snapshot.changes.count == 1)
    let prefix = ["--no-optional-locks", "-c", "core.fsmonitor=false", "-C", fixture.root.path]
    #expect(script.arguments == [
        prefix + ["rev-parse", "--show-toplevel"],
        prefix + ["rev-parse", "--absolute-git-dir"],
        prefix + ["branch", "--show-current"],
        prefix + ["status", "--porcelain=v1", "-z", "--untracked-files=normal"],
        prefix + ["rev-parse", "--verify", "--quiet", "HEAD"]
    ])
}

@Test func gitInspectionUncancelledExitErrorKeepsStatusAndMergedOutput() async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let script = GitInspectionScript { _, _ in
        ControlledGitChild(output: GitInspectionOutput(data: Data("  stdout\nstderr 日本語\n".utf8), status: 128))
    }
    do {
        _ = try await GitRepository(makeProcess: script.make).inspect(fixture.root)
        Issue.record("Expected Git exit error")
    } catch {
        let failure = error as NSError
        #expect(failure.domain == "Git")
        #expect(failure.code == 128)
        #expect(failure.localizedDescription == "stdout\nstderr 日本語")
    }
    #expect(script.arguments.count == 1)
}

@Test(arguments: [true, false])
func gitInspectionFoundationChildIsTerminatedAndReaped(duringRegistration: Bool) async throws {
    let input = Pipe()
    let launch = GitInspectionBarrier()
    let native = GitInspectionProcess(arguments: [], executableURL: URL(fileURLWithPath: "/bin/cat"), standardInput: input)
    let child = ObservedGitChild(native, launchGate: duringRegistration ? launch : nil)
    let task = Task { try await GitInspectionCommand(process: child).output() }
    defer {
        task.cancel()
        launch.open()
        native.terminate()
        input.fileHandleForWriting.closeFile()
    }
    try await child.launched.wait()
    if !duringRegistration {
        try await child.collecting.wait()
        try input.fileHandleForWriting.write(contentsOf: Data("owned output 日本語\n".utf8))
    }
    task.cancel()
    launch.open()
    try await child.reaped.wait()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(child.terminations == 1)
    let output = try #require(child.collected)
    #expect(output.status != 0)
    #expect(child.reaped.isOpen)
}

@Test func gitInspectionFoundationDrainsLargeOutputAndCompletedCancellationCannotTouchNextChild() async throws {
    let inputA = Pipe(), inputB = Pipe()
    let nativeA = GitInspectionProcess(arguments: [], executableURL: URL(fileURLWithPath: "/bin/cat"), standardInput: inputA)
    let nativeB = GitInspectionProcess(arguments: [], executableURL: URL(fileURLWithPath: "/bin/cat"), standardInput: inputB)
    let first = ObservedGitChild(nativeA), second = ObservedGitChild(nativeB)
    let completed = GitInspectionBarrier(), finish = GitInspectionBarrier()
    let payload = Data(String(repeating: "Prüfung 日本語\n", count: 32_768).utf8)
    let a = Task {
        let output = try await GitInspectionCommand(process: first).output()
        completed.open()
        try await finish.wait()
        return output
    }
    defer {
        a.cancel()
        finish.open()
        nativeA.terminate()
        nativeB.terminate()
        inputA.fileHandleForWriting.closeFile()
        inputB.fileHandleForWriting.closeFile()
    }
    try await first.collecting.wait()
    let writer = GitInspectionInputWriter(inputA, data: payload)
    writer.start()
    try await writer.finished.wait()
    try writer.result.get()
    try await completed.wait()
    let b = Task { try await GitInspectionCommand(process: second).output() }
    defer { b.cancel() }
    try await second.collecting.wait()
    a.cancel()
    finish.open()
    let output = try await a.value
    #expect(output.status == 0)
    #expect(output.data == payload)
    #expect(first.reaped.isOpen)
    #expect(first.terminations == 0)
    #expect(second.terminations == 0)
    b.cancel()
    try await second.reaped.wait()
    await #expect(throws: CancellationError.self) { try await b.value }
    #expect(second.reaped.isOpen)
    #expect(second.terminations == 1)
}

private enum GitInspectionTestError: Error { case launch, collection, barrierTimedOut }

@Test func gitInspectionCancelsARealGitChildBeforeStartingTheNextCommand() async throws {
    let fixture = try GitInspectionFolder()
    defer { fixture.cleanup() }
    let input = Pipe()
    let native = GitInspectionProcess(arguments: ["-C", fixture.root.path, "hash-object", "--stdin"],
                                      standardInput: input)
    let child = ObservedGitChild(native)
    let script = GitInspectionScript { _, _ in child }
    let repository = GitRepository(makeProcess: script.make)
    let task = Task { try await repository.inspect(fixture.root) }
    defer {
        task.cancel()
        native.terminate()
        input.fileHandleForWriting.closeFile()
    }
    // Keep Git's stdin open so this owned child cannot finish before cancellation.
    try await child.collecting.wait()
    task.cancel()
    try await child.reaped.wait()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(child.terminations == 1)
    #expect(try #require(child.collected).status != 0)
    #expect(script.arguments.count == 1)
}

// Deadlines only bound broken tests; ordering assertions use explicit barriers.
private final class GitInspectionBarrier: @unchecked Sendable {
    private let condition = NSCondition()
    private var opened = false
    private var waiters: [CheckedContinuation<Void, any Error>] = []

    var isOpen: Bool { condition.withLock { opened } }

    func open() {
        let pending = condition.withLock {
            opened = true
            condition.broadcast()
            let pending = waiters
            waiters.removeAll()
            return pending
        }
        for waiter in pending { waiter.resume() }
    }

    func waitSynchronously() throws {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date().addingTimeInterval(10)
        while !opened {
            if !condition.wait(until: deadline), !opened { throw GitInspectionTestError.barrierTimedOut }
        }
    }

    func wait() async throws {
        try await withCheckedThrowingContinuation { continuation in
            let ready = condition.withLock {
                if opened { return true }
                waiters.append(continuation)
                return false
            }
            if ready { continuation.resume() }
            else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 10) { self.expireWaiters() }
            }
        }
    }

    private func expireWaiters() {
        let pending = condition.withLock {
            let pending = waiters
            waiters.removeAll()
            return pending
        }
        for waiter in pending { waiter.resume(throwing: GitInspectionTestError.barrierTimedOut) }
    }
}

private final class ControlledGitChild: GitInspectionChild, @unchecked Sendable {
    let launched = GitInspectionBarrier(), collecting = GitInspectionBarrier(), reaped = GitInspectionBarrier()
    private let launchGate: GitInspectionBarrier?
    private let collectionGate: GitInspectionBarrier?
    private let output: GitInspectionOutput
    private let launchFails: Bool
    private let collectionFails: Bool
    private let lock = NSLock()
    private var terminationCount = 0

    init(launchGate: GitInspectionBarrier? = nil, collectionGate: GitInspectionBarrier? = nil,
         output: GitInspectionOutput = GitInspectionOutput(data: Data(), status: 0),
         launchFails: Bool = false, collectionFails: Bool = false) {
        self.launchGate = launchGate
        self.collectionGate = collectionGate
        self.output = output
        self.launchFails = launchFails
        self.collectionFails = collectionFails
    }

    var terminations: Int { lock.withLock { terminationCount } }

    func launch() throws {
        launched.open()
        try launchGate?.waitSynchronously()
        if launchFails { throw GitInspectionTestError.launch }
    }

    func collect() throws -> GitInspectionOutput {
        collecting.open()
        defer { reaped.open() }
        try collectionGate?.waitSynchronously()
        if collectionFails { throw GitInspectionTestError.collection }
        return output
    }

    func terminate() { lock.withLock { terminationCount += 1 } }
}

private final class ObservedGitChild: GitInspectionChild, @unchecked Sendable {
    let launched = GitInspectionBarrier(), collecting = GitInspectionBarrier(), reaped = GitInspectionBarrier()
    private let child: GitInspectionProcess
    private let launchGate: GitInspectionBarrier?
    private let lock = NSLock()
    private var terminationCount = 0
    private var result: GitInspectionOutput?

    init(_ child: GitInspectionProcess, launchGate: GitInspectionBarrier? = nil) {
        self.child = child
        self.launchGate = launchGate
    }

    var terminations: Int { lock.withLock { terminationCount } }
    var collected: GitInspectionOutput? { lock.withLock { result } }

    func launch() throws {
        try child.launch()
        launched.open()
        do { try launchGate?.waitSynchronously() }
        catch {
            // Once launch succeeds, keep collection responsible for reaping on test failure too.
            Issue.record("Post-launch barrier failed: \(error)")
        }
    }

    func collect() throws -> GitInspectionOutput {
        collecting.open()
        defer { reaped.open() }
        let output = try child.collect()
        lock.withLock { result = output }
        return output
    }

    func terminate() {
        lock.withLock { terminationCount += 1 }
        child.terminate()
    }
}

private final class GitInspectionInputWriter: @unchecked Sendable {
    let finished = GitInspectionBarrier()
    private let input: Pipe
    private let data: Data
    private let lock = NSLock()
    private var outcome: Result<Void, any Error> = .failure(GitInspectionTestError.barrierTimedOut)

    init(_ input: Pipe, data: Data) {
        self.input = input
        self.data = data
    }

    var result: Result<Void, any Error> { lock.withLock { outcome } }

    func start() {
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try self.input.fileHandleForWriting.write(contentsOf: self.data) }
            self.input.fileHandleForWriting.closeFile()
            self.lock.withLock { self.outcome = result }
            self.finished.open()
        }
    }
}

private final class GitInspectionScript: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [[String]] = []
    private let response: @Sendable (Int, [String]) -> any GitInspectionChild

    init(_ response: @escaping @Sendable (Int, [String]) -> any GitInspectionChild) { self.response = response }
    var arguments: [[String]] { lock.withLock { requests } }

    func make(_ arguments: [String]) -> any GitInspectionChild {
        let index = lock.withLock {
            let index = requests.count
            requests.append(arguments)
            return index
        }
        return response(index, arguments)
    }
}

private struct GitInspectionFolder: Sendable {
    let root: URL

    init() throws {
        let location = FileManager.default.temporaryDirectory.appendingPathComponent("GitInspectionCancellation-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: location.appendingPathComponent(".git"), withIntermediateDirectories: true)
        root = URL(fileURLWithPath: location.path).resolvingSymlinksInPath()
    }

    var rootOutput: GitInspectionOutput { GitInspectionOutput(data: Data((root.path + "\n").utf8), status: 0) }

    func response(to arguments: [String]) -> any GitInspectionChild {
        let command = Array(arguments.dropFirst(5))
        let text: String
        switch command {
        case ["rev-parse", "--show-toplevel"]: return ControlledGitChild(output: rootOutput)
        case ["rev-parse", "--absolute-git-dir"]: text = root.appendingPathComponent(".git").path + "\n"
        case ["branch", "--show-current"]: text = "main\n"
        case ["status", "--porcelain=v1", "-z", "--untracked-files=normal"]: text = "R  Prüfung 日本語.txt\0Original.txt\0"
        case ["rev-parse", "--verify", "--quiet", "HEAD"]:
            return ControlledGitChild(output: GitInspectionOutput(data: Data(), status: 1))
        default: return ControlledGitChild(launchFails: true)
        }
        return ControlledGitChild(output: GitInspectionOutput(data: Data(text.utf8), status: 0))
    }

    func cleanup() {
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record("Cannot remove owned fixture: \(error)") }
    }
}
