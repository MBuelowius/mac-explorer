// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IStorageHistory: AnyObject {
    var operationType: FileOperationType { get }
    var source: [any IStorageItemWithPath] { get }
    var destination: [any IStorageItemWithPath]? { get }

    func modify(_ newHistory: any IStorageHistory)
    func modify(_ operationType: FileOperationType, source: [any IStorageItemWithPath], destination: [any IStorageItemWithPath]?)
}
