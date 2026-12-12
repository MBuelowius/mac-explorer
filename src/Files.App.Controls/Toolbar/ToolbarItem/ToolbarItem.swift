// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

public enum ToolbarLabelMode: Sendable {
    case iconsOnly, labelsOnly, iconsAndLabels
}

@MainActor
public final class ToolbarItem {
    public var itemType: ToolbarItemTypes { didSet { changed.send() } }
    public var overflowBehavior: OverflowBehaviors { didSet { changed.send() } }
    public var label: String { didSet { changed.send() } }
    public var subItems: [ToolbarItem] = [] { didSet { changed.send() } }
    public var content: NSView? { didSet { changed.send() } }
    public var themedIcon: String? { didSet { changed.send() } }
    public var isTrailingAligned = false { didSet { changed.send() } }
    public var showsLabel: Bool? { didSet { changed.send() } }
    public var iconSize: CGFloat = 16 { didSet { changed.send() } }
    public var isChecked = false { didSet { if oldValue != isChecked { changed.send() } } }
    public var isIndeterminate = false { didSet { if oldValue != isIndeterminate { changed.send() } } }
    public var isEnabled = true { didSet { changed.send() } }
    public var keyboardAcceleratorTextOverride: String? { didSet { changed.send() } }
    public var groupName: String?
    public var command: ((Any?) -> Void)?
    public var commandParameter: Any?

    let changed = PassthroughSubject<Void, Never>()

    public init(
        itemType: ToolbarItemTypes = .content,
        label: String = "",
        themedIcon: String? = nil,
        overflowBehavior: OverflowBehaviors = .auto,
        command: ((Any?) -> Void)? = nil
    ) {
        self.itemType = itemType
        self.label = label
        self.themedIcon = themedIcon
        self.overflowBehavior = overflowBehavior
        self.command = command
    }
}
