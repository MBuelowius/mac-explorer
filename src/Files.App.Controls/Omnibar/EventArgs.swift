// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

public struct OmnibarQuerySubmittedEventArgs {
    public let mode: OmnibarMode
    public let item: Any?
    public let text: String
}

public struct OmnibarSuggestionChosenEventArgs {
    public let mode: OmnibarMode
    public let selectedItem: Any
}

public struct OmnibarTextChangedEventArgs {
    public let mode: OmnibarMode
    public let reason: OmnibarTextChangeReason
}

public struct OmnibarModeChangedEventArgs {
    public let oldMode: OmnibarMode?
    public let newMode: OmnibarMode
}

public struct OmnibarIsFocusedChangedEventArgs {
    public let isFocused: Bool
}
