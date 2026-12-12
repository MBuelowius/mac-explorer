// Copyright (c) Files Community
// Licensed under the MIT License.

// macOS: C# source-generator metadata -> associated actions declared on the Swift command type.
public protocol GeneratedRichCommandAttribute {
    static var associatedActions: [Any.Type] { get }
}
