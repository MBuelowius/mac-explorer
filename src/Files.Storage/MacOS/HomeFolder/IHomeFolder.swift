// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

public protocol IHomeFolder: IFolder {
    func getQuickAccessFolderAsync() -> AsyncThrowingStream<any IStorableChild, Error>
    func getLogicalDrivesAsync() -> AsyncThrowingStream<any IStorableChild, Error>
    func getNetworkLocationsAsync() -> AsyncThrowingStream<any IStorableChild, Error>
}
