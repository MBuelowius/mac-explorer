// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class HomeViewModel {
    let settings: any IGeneralSettingsService

    init(settings: any IGeneralSettingsService = Ioc.default.getRequiredService(IGeneralSettingsService.self)) {
        self.settings = settings
    }

    var widgetKinds: [WidgetContainerItem.Kind] {
        WidgetContainerItem.Kind.allCases.filter { settings[keyPath: $0.visibility] }
    }

    func toggleWidget(_ kind: WidgetContainerItem.Kind) {
        settings[keyPath: kind.visibility].toggle()
    }
}
