// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

struct NoSizeProvider: ISizeProvider {
    let sizeChanged = PassthroughSubject<SizeChangedEventArgs, Never>()
    func cleanAsync() async {}
    func clearAsync() async {}
    func updateAsync(_ path: String) async throws -> Int64? { nil }
    func tryGetSize(_ path: String) -> Int64? { nil }
}
