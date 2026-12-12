// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
protocol IGroupedCollectionHeader: AnyObject {
    var model: GroupedHeaderViewModel { get set }
}
