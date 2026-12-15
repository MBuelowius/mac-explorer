// Copyright (c) Files Community
// Licensed under the MIT License.

struct BranchItem: Sendable, Equatable {
    let name: String
    let isHead: Bool
    let isRemote: Bool
    let aheadBy: Int?
    let behindBy: Int?
}
