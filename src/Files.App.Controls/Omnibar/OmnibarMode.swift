// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
public final class OmnibarMode {
    public var text: String { didSet { if text != oldValue { owner?.modeTextChanged(self) } } }
    public var isDefault: Bool
    public var placeholderText: String { didSet { owner?.modePresentationChanged() } }
    public var modeName: String { didSet { owner?.modePresentationChanged() } }
    public var contentOnInactive: NSView? { didSet { owner?.modePresentationChanged() } }
    public var iconOnActive: String? { didSet { owner?.modePresentationChanged() } }
    public var iconOnInactive: String? { didSet { owner?.modePresentationChanged() } }
    public var textMemberPath: String
    public var updateTextOnSelect = true
    public var updateTextOnArrowKeys = true
    public var isAutoFocusEnabled = false
    public var isFirstSuggestionAutoSelected = false { didSet { owner?.modeSuggestionsChanged(self) } }
    public var itemsSource: [Any] = [] { didSet { owner?.modeSuggestionsChanged(self) } }
    public var itemTemplate: ((Any) -> NSView)? { didSet { owner?.modeSuggestionsChanged(self) } }

    let modeButton = ToolbarButton()
    weak var owner: Omnibar?

    public init(
        modeName: String, text: String = "", placeholderText: String = "",
        textMemberPath: String = "", isDefault: Bool = false,
        iconOnActive: String? = nil, iconOnInactive: String? = nil,
        contentOnInactive: NSView? = nil
    ) {
        self.modeName = modeName
        self.text = text
        self.placeholderText = placeholderText
        self.textMemberPath = textMemberPath
        self.isDefault = isDefault
        self.iconOnActive = iconOnActive
        self.iconOnInactive = iconOnInactive
        self.contentOnInactive = contentOnInactive
        modeButton.cornerRadius = 17
        modeButton.drawsHoverStroke = false
        modeButton.showsLabel = false
        modeButton.click = { [weak self] in
            guard let self else { return }
            self.owner?.activate(self)
        }
    }

    func displayText(for item: Any) -> String {
        if let string = item as? String { return string }
        return (item as? any IOmnibarTextMemberPathProvider)?.getTextMemberPath(textMemberPath) ?? ""
    }
}
