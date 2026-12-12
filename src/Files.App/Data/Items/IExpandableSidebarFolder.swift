// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
protocol IExpandableSidebarFolder: AnyObject {
    var isExpandableFolder: Bool { get set }
    var hasUnrealizedChildren: Bool { get set }
}
