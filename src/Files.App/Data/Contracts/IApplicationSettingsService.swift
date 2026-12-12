// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IApplicationSettingsService: IBaseSettingsService {
    var hasClickedReviewPrompt: Bool { get set }
    var hasClickedSponsorPrompt: Bool { get set }
    var showRunningAsAdminPrompt: Bool { get set }
    var showDataStreamsAreHiddenPrompt: Bool { get set }
}
