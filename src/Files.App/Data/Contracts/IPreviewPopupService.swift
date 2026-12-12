// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
protocol IPreviewPopupService: AnyObject {
    func togglePreviewPopupAsync(_ path: String) async throws
}
