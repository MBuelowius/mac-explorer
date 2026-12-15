// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class SignaturesViewModel {
    private(set) var signatures: [SignatureInfoItem] = []
    private(set) var isLoaded = false
    // macOS: the CancellationTokenSource -> the loading Task, cancelled in dispose().
    @ObservationIgnored private var task: Task<Void, Never>?

    var noSignatureFound: Bool { isLoaded && signatures.isEmpty }

    init(_ item: ListedItem) {
        guard let itemPath = item.itemPath else { return }
        task = Task { [weak self] in
            let signatures = await DigitalSignaturesUtil.loadItemSignatures(itemPath)
            guard !Task.isCancelled else { return }
            self?.signatures = signatures
            self?.isLoaded = true
        }
    }

    func dispose() {
        task?.cancel()
    }
}
