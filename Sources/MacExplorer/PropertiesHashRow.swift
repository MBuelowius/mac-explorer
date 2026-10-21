import AppKit
import ExplorerCore

// Interaction and algorithm rows ported from Files Community HashesPage.xaml (MIT).
private struct PropertiesHashResult: Sendable {
    let source: String
    let comparison: String?
}

@MainActor
final class PropertiesHashRow: NSStackView {
    let algorithm: FilesUI.HashAlgorithm
    private let url: URL
    private let result = NSTextField(wrappingLabelWithString: "Not calculated")
    private let message = NSTextField(wrappingLabelWithString: "")
    private let compute = NSButton(title: "Compute", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)
    private let progress = NSProgressIndicator()
    private let compareFileButton = NSButton(title: "Compare File", target: nil, action: nil)
    private var comparisonURL: URL?
    private var comparingFile = false
    private var digest: String?
    private var work: Task<PropertiesHashResult, Error>?
    private var presentation: Task<Void, Never>?
    private var expected = ""

    init(url: URL, algorithm: FilesUI.HashAlgorithm) {
        self.url = url
        self.algorithm = algorithm
        super.init(frame: .zero)
        orientation = .vertical; alignment = .leading; spacing = 6
        let name = NSTextField(labelWithString: algorithm.title)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        compute.target = self; compute.action = #selector(calculate)
        cancelButton.target = self; cancelButton.action = #selector(cancel)
        compareFileButton.target = self; compareFileButton.action = #selector(calculateComparison)
        compareFileButton.isEnabled = false
        compareFileButton.setAccessibilityLabel("Compare file using \(algorithm.title)")
        copyButton.target = self; copyButton.action = #selector(copyDigest)
        compute.setAccessibilityLabel("Compute \(algorithm.title) checksum")
        cancelButton.setAccessibilityLabel("Cancel \(algorithm.title) checksum")
        copyButton.setAccessibilityLabel("Copy \(algorithm.title) checksum")
        cancelButton.isEnabled = false; copyButton.isEnabled = false
        progress.style = .spinning; progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        let actions = NSStackView(views: [name, progress, compute, cancelButton, copyButton])
        actions.spacing = 8
        addArrangedSubview(actions)
        addArrangedSubview(compareFileButton)
        result.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        result.isSelectable = true
        result.setAccessibilityLabel("\(algorithm.title) checksum")
        addArrangedSubview(result); addArrangedSubview(message)
        result.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        message.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setComparisonFile(_ url: URL) {
        cancel()
        comparisonURL = url
        message.stringValue = ""
        compareFileButton.isEnabled = true
    }
    @objc private func calculate() { run(comparison: nil) }
    @objc private func calculateComparison() {
        guard let comparisonURL else { return }
        run(comparison: comparisonURL)
    }
    private func run(comparison: URL?) {
        cancel()
        comparingFile = comparison != nil
        digest = nil; copyButton.isEnabled = false
        result.stringValue = "Calculating…"; message.stringValue = ""
        compute.isEnabled = false; compareFileButton.isEnabled = false; cancelButton.isEnabled = true; progress.startAnimation(nil)
        let url = url, algorithm = algorithm.id
        let task = Task.detached(priority: .utility) {
            let source = try FilesNativeCore.checksum(url, algorithm: algorithm)
            if let comparison {
                let other = try FilesNativeCore.checksum(comparison, algorithm: algorithm)
                return PropertiesHashResult(source: source, comparison: other)
            }
            return PropertiesHashResult(source: source, comparison: nil)
        }
        work = task
        presentation = Task { [weak self] in
            do {
                let value = try await task.value
                guard !Task.isCancelled, let self else { return }
                self.digest = value.source; self.result.stringValue = value.source
                self.copyButton.isEnabled = true
                self.finish()
                if let other = value.comparison {
                    self.message.stringValue = value.source == other ? "Files match for \(self.algorithm.title)." : "Files do not match for \(self.algorithm.title)."
                } else { self.compare(self.expected) }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.result.stringValue = error.localizedDescription; self.finish()
            }
        }
    }
    private func finish() {
        work = nil; presentation = nil
        compute.isEnabled = true; compareFileButton.isEnabled = comparisonURL != nil; cancelButton.isEnabled = false; progress.stopAnimation(nil)
    }
    @objc func cancel() {
        let running = work != nil
        presentation?.cancel(); work?.cancel(); finish()
        if running { result.stringValue = "Cancelled" }
    }
    func compare(_ input: String) {
        if comparingFile {
            cancel()
            comparingFile = false
        }
        expected = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expected.isEmpty else { message.stringValue = ""; return }
        guard expected.count == algorithm.digestLength, expected.allSatisfy({ $0.isASCII && $0.isHexDigit }) else {
            message.stringValue = "Expected \(algorithm.digestLength) hexadecimal characters for \(algorithm.title)."; return
        }
        guard let digest else { message.stringValue = "Compute \(algorithm.title) to compare."; return }
        message.stringValue = expected.caseInsensitiveCompare(digest) == .orderedSame ? "Checksums match." : "Checksums do not match."
    }
    @objc private func copyDigest() {
        guard let digest else { return }
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(digest, forType: .string)
    }
    deinit { work?.cancel(); presentation?.cancel() }
}
