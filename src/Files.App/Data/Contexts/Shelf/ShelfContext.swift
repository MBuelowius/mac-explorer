// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
@Observable
final class ShelfContext: IShelfContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    var selectedItems: [ShelfItem] = [] { didSet { propertyChanged.send("selectedItems") } }
    var hasSelection: Bool { !selectedItems.isEmpty }
}
