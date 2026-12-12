// Copyright (c) Files Community
// Licensed under the MIT License.

public protocol IWrapper<Inner> {
    associatedtype Inner

    var inner: Inner { get }
}
