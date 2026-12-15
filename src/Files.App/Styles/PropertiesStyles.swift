// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Observation

// macOS: the PropertiesStyles resource dictionary -> factories for the same name/value rows, separators and the 14pt
// tab padding, in system fonts and semantic colours.
@MainActor
enum PropertiesStyles {
    static let propertyNameWidth: CGFloat = 150

    // PropertiesTab: a vertical stack with 14pt padding, scrolled when the page is taller than the window.
    static func tab(_ views: [NSView]) -> NSScrollView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28).isActive = true }
        let document = FlippedView()
        document.fill(with: stack)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor)
        ])
        return scroll
    }

    static func propertyName(_ resourceKey: String) -> NSTextField {
        let label = NSTextField(labelWithString: resourceKey.getLocalizedResource())
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return label
    }

    static func propertyValue(_ text: String = "") -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = true
        label.lineBreakMode = .byCharWrapping
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    static func separator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }

    static func sectionHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.systemFontSize + 2, weight: .semibold)
        return label
    }

    // Rows of a property name and its value. Hide a row with grid.row(at:).isHidden.
    static func grid(_ rows: [[NSView]]) -> NSGridView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 8
        grid.columnSpacing = 12
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).width = propertyNameWidth
        return grid
    }

    // Runs update now and again after each change to the observable state it reads, while view is alive.
    static func observe(_ view: NSView, _ update: @escaping @MainActor () -> Void) {
        withObservationTracking(update) { [weak view] in
            Task { @MainActor in if let view { observe(view, update) } }
        }
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
