// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
@Observable
final class TagsContext: ITagsContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    var taggedItems: [(path: String, isFolder: Bool)] = [] { didSet { propertyChanged.send("taggedItems") } }
}
