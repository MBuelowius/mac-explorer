// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import Darwin
import Foundation

public struct MacOSFolderChangeEventArgs {
    public let changeType: DispatchSource.FileSystemEvent
    public let path: String
}

@MainActor
public final class MacOSFolderChangeWatcher: IWatcher {
    public let folderChanged = PassthroughSubject<MacOSFolderChangeEventArgs, Never>()
    private let url: URL
    private var source: (any DispatchSourceFileSystemObject)?
    private var generation = 0

    public init(url: URL) { self.url = url }

    // macOS: Shell change notifications -> a DispatchSource watching the directory vnode for invalidation.
    public func startWatcher() throws {
        guard source == nil else { return }
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .attrib, .revoke], queue: .main
        )
        self.source = source
        let generation = self.generation
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == generation, let source = self.source else { return }
                self.folderChanged.send(.init(changeType: source.data, path: self.url.path))
            }
        }
        source.setCancelHandler { _ = close(descriptor) }
        source.activate()
    }

    public func stopWatcher() {
        generation += 1
        source?.cancel()
        source = nil
    }

    isolated deinit { source?.cancel() }
}
