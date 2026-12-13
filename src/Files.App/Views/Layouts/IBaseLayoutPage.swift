// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IBaseLayoutPage: AnyObject {
    var isRenamingItem: Bool { get }
    var selectedItems: [ListedItem] { get }
    var commandsViewModel: BaseLayoutViewModel { get }
    func focusItems()
    func startRename()
}
