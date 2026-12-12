// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

public protocol IMacOSStorable: IStorableChild {
    var url: URL { get }
    var attributes: MacOSStorable.Attributes { get }
}
