// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

final class UserSizeProvider: ISizeProvider {
    let sizeChanged = PassthroughSubject<SizeChangedEventArgs, Never>()
    private var provider = DrivesSizeProvider()
    private var forwarding: AnyCancellable?
    private var settingChanges: AnyCancellable?

    init(settings: any IFoldersSettingsService) {
        subscribeToProvider()
        settingChanges = settings.propertyChanged.sink { [weak self] key in
            guard key == "CalculateFolderSizes", let self else { return }
            provider = DrivesSizeProvider()
            subscribeToProvider()
        }
    }

    func cleanAsync() async throws { try await provider.cleanAsync() }
    func clearAsync() async { await provider.clearAsync() }
    func tryGetSize(_ path: String) -> Int64? { provider.tryGetSize(path) }

    @discardableResult
    func updateAsync(_ path: String) async throws -> Int64? {
        let current = provider
        let size = try await current.updateAsync(path)
        return provider === current ? size : nil
    }

    private func subscribeToProvider() {
        forwarding = provider.sizeChanged.sink { [weak self] in self?.sizeChanged.send($0) }
    }
}
