// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
@Observable
final class MultitaskingContext: IMultitaskingContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    @ObservationIgnored private var controlChanges: AnyCancellable?

    // macOS: WinUI tab loading, context menu and focus events -> current AppKit tab controller state.
    weak var control: (any ITabBar)? {
        didSet {
            controlChanges = control?.propertyChanged.sink { [weak self] name in self?.propertyChanged.send(name) }
            propertyChanged.send("")
        }
    }

    var tabCount: Int { control?.items.count ?? 0 }
    var currentTabIndex: Int? { control?.currentTabIndex }
    var selectedTabIndex: Int? { control?.selectedTabIndex ?? currentTabIndex }
    var currentTabItem: TabBarItem? { item(at: currentTabIndex) }
    var selectedTabItem: TabBarItem? { item(at: selectedTabIndex) }

    private func item(at index: Int?) -> TabBarItem? {
        guard let items = control?.items, let index, items.indices.contains(index) else { return nil }
        return items[index]
    }
}
