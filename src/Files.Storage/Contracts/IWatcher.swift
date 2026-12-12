// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
public protocol IWatcher: AnyObject {
    func startWatcher() throws
    func stopWatcher()
}
