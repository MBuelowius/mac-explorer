// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol ISizeProvider: Sendable {
    var sizeChanged: PassthroughSubject<SizeChangedEventArgs, Never> { get }
    func cleanAsync() async throws
    func clearAsync() async
    @discardableResult func updateAsync(_ path: String) async throws -> Int64?
    func tryGetSize(_ path: String) -> Int64?
}
