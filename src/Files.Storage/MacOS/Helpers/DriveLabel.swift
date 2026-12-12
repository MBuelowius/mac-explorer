// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum DriveLabel {
    // macOS: Windows drive labels and UDF queries -> localized volume names.
    public static func getExtendedDriveLabel(_ url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.volumeLocalizedNameKey, .volumeNameKey])
        return values.volumeLocalizedName ?? values.volumeName ?? url.lastPathComponent
    }
}
