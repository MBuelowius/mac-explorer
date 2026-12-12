// Copyright (c) Files Community
// Licensed under the MIT License.

struct SizeChangedEventArgs {
    let path: String
    var newSize: Int64 = 0
    var valueState: SizeChangedValueState = .none
}
