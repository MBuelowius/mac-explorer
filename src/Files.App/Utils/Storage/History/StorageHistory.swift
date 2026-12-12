// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class StorageHistory: IStorageHistory {
    private(set) var operationType: FileOperationType
    private(set) var source: [any IStorageItemWithPath]
    private(set) var destination: [any IStorageItemWithPath]?

    init(_ operationType: FileOperationType, source: [any IStorageItemWithPath], destination: [any IStorageItemWithPath]? = nil) {
        self.operationType = operationType
        self.source = source
        self.destination = destination
    }

    convenience init(_ operationType: FileOperationType, source: any IStorageItemWithPath, destination: (any IStorageItemWithPath)? = nil) {
        self.init(operationType, source: [source], destination: destination.map { [$0] })
    }

    func modify(_ newHistory: any IStorageHistory) {
        modify(newHistory.operationType, source: newHistory.source, destination: newHistory.destination)
    }

    func modify(_ operationType: FileOperationType, source: [any IStorageItemWithPath], destination: [any IStorageItemWithPath]?) {
        self.operationType = operationType
        self.source = source
        self.destination = destination
    }

    func modify(_ operationType: FileOperationType, source: any IStorageItemWithPath, destination: (any IStorageItemWithPath)?) {
        modify(operationType, source: [source], destination: destination.map { [$0] })
    }
}
