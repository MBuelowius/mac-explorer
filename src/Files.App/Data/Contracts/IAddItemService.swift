// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared

@MainActor
protocol IAddItemService: AnyObject {
    func initializeAsync() async
    func getEntries() -> [ShellNewEntry]?
}
