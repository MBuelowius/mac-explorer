// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
public protocol IOmnibarTextMemberPathProvider {
    func getTextMemberPath(_ textMemberPath: String) -> String?
}
