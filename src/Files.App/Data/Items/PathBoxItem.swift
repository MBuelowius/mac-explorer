// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
struct PathBoxItem {
    var title: String?
    var path: String?
    var chevronToolTip: String?

    // macOS: fully qualified Windows paths -> absolute POSIX paths.
    var isChevronVisible: Bool { path?.hasPrefix("/") == true }
}
