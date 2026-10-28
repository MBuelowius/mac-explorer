import AppKit
import ExplorerCore

// Shared by properties rows and the standalone sheet so a dismissed or superseded
// consent prompt cannot start a download or publish an old checksum.
@MainActor
final class ChecksumOperation {
    typealias Consent = @Sendable ([URL]) async throws -> Bool
    typealias Phase = @Sendable (FileChecksum.Phase) async -> Void
    typealias Calculate = @Sendable ([URL], String, Consent, Phase) async throws -> [String]
    typealias PresentConsent = @MainActor ([URL], NSWindow?, @escaping @MainActor (Bool) -> Void) -> (@MainActor () -> Void)

    private let calculate: Calculate
    private let presentConsent: PresentConsent
    private var generation: UUID?
    private var work: Task<[String], Error>?
    private(set) var task: Task<Void, Never>?
    private var consent: CheckedContinuation<Bool, Error>?
    private var consentID: UUID?
    private var dismissConsent: (@MainActor () -> Void)?
    private weak var window: NSWindow?
    private var closeObservers: [NSObjectProtocol] = []
    private var update: (@MainActor (FileChecksum.Phase) -> Void)?

    init(
        calculate: @escaping Calculate = { urls, algorithm, consent, phase in
            try await FileChecksum.calculate(urls, algorithm: algorithm, requestDownloadConsent: consent, phase: phase)
        },
        presentConsent: @escaping PresentConsent = ChecksumOperation.presentDownloadConsent
    ) {
        self.calculate = calculate
        self.presentConsent = presentConsent
    }

    func start(
        urls: [URL], algorithm: String, window: NSWindow?,
        update: @escaping @MainActor (FileChecksum.Phase) -> Void,
        completion: @escaping @MainActor (Result<[String], Error>) -> Void
    ) {
        cancel()
        let id = UUID()
        generation = id
        self.window = window
        self.update = update
        var owner = window
        while let observed = owner {
            closeObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: observed, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
            owner = observed.sheetParent
        }
        let calculate = calculate
        let work = Task.detached(priority: .utility) { [weak self] in
            try await calculate(urls, algorithm, { [weak self] pending in
                try await withCheckedThrowingContinuation { continuation in
                    Task { @MainActor [weak self] in
                        guard let self else { continuation.resume(throwing: CancellationError()); return }
                        self.askConsent(pending, id: id, continuation: continuation)
                    }
                }
            }, { [weak self] phase in
                await self?.report(phase, id: id)
            })
        }
        self.work = work
        task = Task { [weak self] in
            let result = await work.result
            guard !Task.isCancelled, let self, self.generation == id else { return }
            self.clear()
            completion(result)
        }
    }

    private func report(_ phase: FileChecksum.Phase, id: UUID) {
        guard generation == id else { return }
        update?(phase)
    }

    private func askConsent(_ urls: [URL], id: UUID, continuation: CheckedContinuation<Bool, Error>) {
        guard generation == id, work?.isCancelled == false else {
            continuation.resume(throwing: CancellationError()); return
        }
        consent = continuation
        let promptID = UUID()
        consentID = promptID
        let dismiss = presentConsent(urls, window) { [weak self] allowed in
            guard let self, self.generation == id, self.consentID == promptID else { return }
            let continuation = self.consent
            self.consent = nil; self.consentID = nil; self.dismissConsent = nil
            continuation?.resume(returning: allowed)
        }
        if generation == id, consent != nil { dismissConsent = dismiss }
        else { dismiss() }
    }

    func cancel() {
        work?.cancel(); task?.cancel()
        clear()
    }

    private func clear() {
        generation = nil
        work = nil; task = nil; update = nil
        closeObservers.forEach(NotificationCenter.default.removeObserver)
        closeObservers.removeAll()
        let continuation = consent, dismiss = dismissConsent
        consent = nil; consentID = nil; dismissConsent = nil
        continuation?.resume(throwing: CancellationError())
        dismiss?()
    }

    private static func presentDownloadConsent(_ urls: [URL], window: NSWindow?, reply: @escaping @MainActor (Bool) -> Void) -> (@MainActor () -> Void) {
        guard let window else { reply(false); return {} }
        let alert = NSAlert()
        alert.messageText = "Download Files to Calculate Checksums?"
        alert.informativeText = urls.map(\.path).joined(separator: "\n")
            + "\n\nThese iCloud files do not have a current local copy. Downloading may use network data. Cancelling stops the checksum; a download already requested from macOS may continue."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Download and Calculate")
        alert.beginSheetModal(for: window) { reply($0 == .alertSecondButtonReturn) }
        return {
            if window.sheets.contains(alert.window) { window.endSheet(alert.window, returnCode: .cancel) }
            alert.window.orderOut(nil)
        }
    }

    isolated deinit { cancel() }
}

extension FileChecksum.Phase {
    var statusText: String {
        switch self {
        case .checkingAvailability: return "Checking local availability…"
        case .awaitingDownloadConsent: return "Waiting for download consent…"
        case .waitingForDownload(let url): return "Waiting for iCloud download: \(url.lastPathComponent)…"
        case .calculating(let url): return "Calculating checksum: \(url.lastPathComponent)…"
        }
    }
}

@MainActor
final class ChecksumSheet: NSObject {
    private let url: URL
    private let alert = NSAlert()
    private let field = NSTextField(wrappingLabelWithString: "")
    private let progress = NSProgressIndicator()
    private let retry = NSButton(title: "Retry", target: nil, action: nil)
    private let operation: ChecksumOperation
    private var parentCloseObserver: NSObjectProtocol?

    init(url: URL, operation: ChecksumOperation = ChecksumOperation()) {
        self.url = url
        self.operation = operation
        super.init()
        alert.messageText = "SHA-256 Checksum"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Copy Checksum").isEnabled = false
        field.isSelectable = true
        field.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        field.lineBreakMode = .byCharWrapping
        field.preferredMaxLayoutWidth = 420
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setAccessibilityLabel("SHA-256 checksum")
        progress.style = .spinning; progress.controlSize = .small
        progress.isIndeterminate = true; progress.isDisplayedWhenStopped = false
        retry.target = self; retry.action = #selector(calculate)
        retry.isHidden = true
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 100))
        for control in [field, progress, retry] {
            control.translatesAutoresizingMaskIntoConstraints = false
            accessory.addSubview(control)
        }
        NSLayoutConstraint.activate([
            accessory.widthAnchor.constraint(equalToConstant: 420),
            accessory.heightAnchor.constraint(equalToConstant: 100),
            field.leadingAnchor.constraint(equalTo: accessory.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: accessory.trailingAnchor),
            field.topAnchor.constraint(equalTo: accessory.topAnchor),
            field.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),
            progress.leadingAnchor.constraint(equalTo: accessory.leadingAnchor),
            progress.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 8),
            progress.widthAnchor.constraint(equalToConstant: 16),
            progress.heightAnchor.constraint(equalToConstant: 16),
            retry.leadingAnchor.constraint(equalTo: accessory.leadingAnchor),
            retry.topAnchor.constraint(equalTo: progress.bottomAnchor, constant: 8),
            retry.bottomAnchor.constraint(lessThanOrEqualTo: accessory.bottomAnchor)
        ])
        alert.accessoryView = accessory
    }

    func present(on window: NSWindow) {
        parentCloseObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self, weak window] _ in
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.operation.cancel()
                if window.sheets.contains(self.alert.window) { window.endSheet(self.alert.window, returnCode: .cancel) }
                self.alert.window.orderOut(nil)
            }
        }
        alert.beginSheetModal(for: window) { [self] response in
            operation.cancel()
            if let parentCloseObserver { NotificationCenter.default.removeObserver(parentCloseObserver) }
            parentCloseObserver = nil
            if response == .alertSecondButtonReturn {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(field.stringValue, forType: .string)
            }
        }
        calculate()
    }

    isolated deinit {
        if let parentCloseObserver { NotificationCenter.default.removeObserver(parentCloseObserver) }
    }

    @objc func calculate() {
        field.stringValue = ""
        retry.isHidden = true
        alert.buttons[0].title = "Cancel"
        alert.buttons[1].isEnabled = false
        progress.startAnimation(nil)
        alert.layout()
        operation.start(urls: [url], algorithm: "SHA256", window: alert.window, update: { [weak self] phase in
            guard let self else { return }
            self.alert.informativeText = phase.statusText
            self.alert.layout()
        }, completion: { [weak self] outcome in
            guard let self else { return }
            self.progress.stopAnimation(nil)
            self.alert.buttons[0].title = "Done"
            switch outcome {
            case .success(let values):
                self.field.stringValue = values[0]
                self.alert.informativeText = self.url.lastPathComponent
                self.alert.buttons[1].isEnabled = true
            case .failure(let error):
                self.alert.informativeText = error.localizedDescription
                self.retry.isHidden = false
            }
            self.alert.layout()
        })
    }
}

@MainActor
extension ExplorerWindow {
    @objc func calculateChecksum(_ sender: Any?) {
        guard commandBrowser.selected.count == 1, let entry = commandBrowser.selected.first, !entry.isDirectory, let window else { return }
        ChecksumSheet(url: entry.url).present(on: window)
    }
}
