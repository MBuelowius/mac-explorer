// Copyright (c) Files Community
// Licensed under the MIT License.

public protocol IPersistable {
    func loadAsync() async throws
    func saveAsync() async throws
}
