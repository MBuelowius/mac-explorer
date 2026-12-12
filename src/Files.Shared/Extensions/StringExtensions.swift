// Copyright (c) Files Community
// Licensed under the MIT License.

public extension String {
    func left(_ length: Int) -> String {
        String(prefix(length))
    }

    func right(_ length: Int) -> String {
        String(suffix(length))
    }
}
