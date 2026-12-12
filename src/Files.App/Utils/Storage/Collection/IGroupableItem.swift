// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IGroupableItem: AnyObject {
    var key: String? { get set }
}
