// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

enum GitCheckoutOptions: Int, Sendable {
    case bringChanges
    case stashChanges
    case discardChanges
    case abortMerge
    case none
}
