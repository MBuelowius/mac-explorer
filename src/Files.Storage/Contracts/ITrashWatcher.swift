// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

public struct TrashEvent: Sendable {
    public let url: URL
    public let oldURL: URL?
}

@MainActor
public protocol ITrashWatcher: IWatcher {
    var itemAdded: PassthroughSubject<TrashEvent, Never> { get }
    var itemDeleted: PassthroughSubject<TrashEvent, Never> { get }
    var itemChanged: PassthroughSubject<TrashEvent, Never> { get }
    var itemRenamed: PassthroughSubject<TrashEvent, Never> { get }
    var refreshRequested: PassthroughSubject<TrashEvent, Never> { get }
}
