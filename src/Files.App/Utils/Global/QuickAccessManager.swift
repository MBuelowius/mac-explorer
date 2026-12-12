// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class QuickAccessManager {
    let quickAccessService: any IQuickAccessService
    let model: PinnedFoldersManager

    init(quickAccessService: any IQuickAccessService) {
        self.quickAccessService = quickAccessService
        model = PinnedFoldersManager(quickAccessService: quickAccessService)
    }
}
