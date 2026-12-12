// Copyright (c) Files Community
// Licensed under the MIT License.


@MainActor
final class ApplicationSettingsService: BaseObservableJsonSettings, IApplicationSettingsService {
    var hasClickedReviewPrompt: Bool {
        get { get(false, key: "HasClickedReviewPrompt") }
        set { set(newValue, key: "HasClickedReviewPrompt") }
    }

    var hasClickedSponsorPrompt: Bool {
        get { get(false, key: "HasClickedSponsorPrompt") }
        set { set(newValue, key: "HasClickedSponsorPrompt") }
    }

    // macOS: the Windows administrator-mode prompt -> retained in JSON for compatibility.
    var showRunningAsAdminPrompt: Bool {
        get { get(true, key: "ShowRunningAsAdminPrompt") }
        set { set(newValue, key: "ShowRunningAsAdminPrompt") }
    }

    // macOS: the NTFS data-stream warning -> retained in JSON for compatibility.
    var showDataStreamsAreHiddenPrompt: Bool {
        get { get(true, key: "ShowDataStreamsAreHiddenPrompt") }
        set { set(newValue, key: "ShowDataStreamsAreHiddenPrompt") }
    }
}
