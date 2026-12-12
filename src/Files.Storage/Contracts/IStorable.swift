// Copyright (c) Files Community
// Licensed under the MIT License.

public protocol IStorable: Sendable {
    var id: String { get }
    var name: String { get }
}

public protocol IStorableChild: IStorable {
    func getParentAsync() async throws -> (any IFolder)?
}
