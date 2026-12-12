// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol ISettingsSharingContext: AnyObject {
    var instance: BaseJsonSettings { get }
}
