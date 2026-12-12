// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol ITagsContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var taggedItems: [(path: String, isFolder: Bool)] { get set }
}
