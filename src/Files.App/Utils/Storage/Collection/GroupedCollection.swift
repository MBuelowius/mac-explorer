// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Observation

@MainActor
@Observable
final class GroupedCollection<Element>: BulkConcurrentObservableCollection<Element>, IGroupedCollectionHeader {
    var model: GroupedHeaderViewModel
    var getExtendedGroupHeaderInfo: ((GroupedCollection<Element>) -> Void)?

    init(key: String, text: String? = nil, items: [Element] = []) {
        let model = GroupedHeaderViewModel()
        model.key = key
        model.text = text ?? key
        self.model = model
        super.init(items)
        itemsDidChange()
    }

    override func itemsDidChange() {
        let resource = count > 1 ? "GroupItemsCount_Plural" : "GroupItemsCount_Singular"
        let template = resource.getLocalizedResource()
        model.countText = template == resource ? count.formatted() : template.replacingOccurrences(of: "{0}", with: count.formatted())
    }

    func initializeExtendedGroupHeaderInfoAsync() {
        guard let getExtendedGroupHeaderInfo else { return }
        getExtendedGroupHeaderInfo(self)
        model.initialized = true
    }
}
