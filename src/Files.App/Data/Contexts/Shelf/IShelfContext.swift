// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IShelfContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var selectedItems: [ShelfItem] { get set }
    var hasSelection: Bool { get }
}
