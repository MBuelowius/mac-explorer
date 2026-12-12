// Copyright (c) Files Community
// Licensed under the MIT License.

public enum ServerChangeNames {
    public static let pinnedFolders = "PinnedFolders"
    public static let recentItems = "RecentItems"
    public static let libraries = "Libraries"
    public static let network = "Network"
    public static let recycleBin = "RecycleBin"
    public static let drives = "Drives"
    public static let updates = "Updates"

    public static func settings(_ fileName: String) -> String {
        "Settings:\(fileName)"
    }
}
