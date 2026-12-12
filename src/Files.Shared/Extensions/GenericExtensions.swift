// Copyright (c) Files Community
// Licensed under the MIT License.

public enum GenericExtensions {
    public static func tryCast<Value>(
        _ value: Any?,
        defaultValue: () -> Value? = { nil }
    ) -> Value? {
        value as? Value ?? defaultValue()
    }
}

public extension Sequence {
    func whereNotNull<Value>() -> LazyMapSequence<LazyFilterSequence<LazyMapSequence<Self, Value?>>, Value>
    where Element == Value? {
        lazy.compactMap { $0 }
    }
}
