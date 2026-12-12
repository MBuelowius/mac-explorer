// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: a Windows ShellNew entry -> data for a new-item template, with no registry dependency.
public struct ShellNewEntry {
    public var `extension`: String?
    public var name: String?
    public var command: String?
    public var iconData: Data?
    public var data: Data?
    public var template: String?

    public init() {}
}
