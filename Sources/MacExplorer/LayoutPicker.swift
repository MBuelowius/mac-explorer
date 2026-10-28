import AppKit
import ExplorerCore

@MainActor
final class LayoutPicker: NSViewController {
    struct Choice { let id: String; let title: String; let symbol: String }
    var choose: ((String) -> Void)?
    var group: ((FileBrowser.IconGrouping) -> Void)?
    var groupDirectionChanged: ((FileGroupDirection) -> Void)?
    var groupDateUnitChanged: ((FileGroupDateUnit) -> Void)?
    var resize: ((Double) -> Void)?
    var toggleHidden: (() -> Void)?
    var toggleExtensions: (() -> Void)?
    var toggleAdaptive: (() -> Void)?
    private let choices: [Choice]
    private var selected: String
    private var layoutButtons: [NSButton] = []
    private var sizeSlider: NSSlider!
    private var sizePresets: NSSegmentedControl!
    private let size: Double
    private let hidden: Bool
    private let extensions: Bool
    private let adaptive: Bool
    private var grouping: FileBrowser.IconGrouping
    private let groupDirection: FileGroupDirection
    private var directionChoice: NSPopUpButton!
    private let dateUnit: FileGroupDateUnit
    private var dateUnitChoice: NSPopUpButton!

    init(choices: [Choice], selected: String, size: Double, hidden: Bool, extensions: Bool, adaptive: Bool = false, grouping: FileBrowser.IconGrouping = .none, groupDirection: FileGroupDirection = .ascending, dateUnit: FileGroupDateUnit = .year) {
        self.choices = choices; self.selected = selected; self.size = size; self.hidden = hidden; self.extensions = extensions
        self.adaptive = adaptive
        self.grouping = grouping
        self.groupDirection = groupDirection
        self.dateUnit = dateUnit
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Programmatic picker") }
    override func loadView() {
        view = NSView()
        let title = NSTextField(labelWithString: "Layout")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let stack = NSStackView(views: [title]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        let layoutGroup = NSStackView()
        layoutGroup.orientation = .vertical
        layoutGroup.alignment = .leading
        layoutGroup.spacing = 8
        layoutGroup.setAccessibilityRole(.radioGroup)
        layoutGroup.setAccessibilityLabel("View layout")
        stack.addArrangedSubview(layoutGroup)
        for start in stride(from: 0, to: choices.count, by: 3) {
            let row = NSStackView(); row.spacing = 8; row.distribution = .fillEqually
            for choice in choices[start..<min(start + 3, choices.count)] {
                let button = LayoutChoiceButton(title: choice.title, image: NSImage(systemSymbolName: choice.symbol, accessibilityDescription: nil)!, target: self, action: #selector(selectLayout(_:)))
                button.identifier = .init(choice.id); button.setButtonType(.radio); button.bezelStyle = .rounded
                button.imagePosition = .imageAbove; button.state = choice.id == selected ? .on : .off
                button.setAccessibilityLabel("\(choice.title) layout")
                button.widthAnchor.constraint(equalToConstant: 92).isActive = true; button.heightAnchor.constraint(equalToConstant: 56).isActive = true
                button.moveSelection = { [weak self, weak button] offset in
                    guard let self, let button, let index = self.layoutButtons.firstIndex(of: button) else { return }
                    let next = (index + offset + self.layoutButtons.count) % self.layoutButtons.count
                    let target = self.layoutButtons[next]
                    target.window?.makeFirstResponder(target)
                    target.performClick(nil)
                }
                layoutButtons.append(button)
                row.addArrangedSubview(button)
            }
            layoutGroup.addArrangedSubview(row)
        }
        // Toolbar.xaml groups layout choices, size presets, and a two-column options grid.
        let sizeLabel = NSTextField(labelWithString: "Item size")
        sizeLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        stack.addArrangedSubview(sizeLabel)
        sizeSlider = NSSlider(value: size, minValue: 24, maxValue: 128, target: self, action: #selector(sizeChanged(_:)))
        sizeSlider.isContinuous = true
        sizeSlider.setAccessibilityLabel("Item size")
        sizeSlider.widthAnchor.constraint(equalToConstant: 292).isActive = true
        stack.addArrangedSubview(sizeSlider)
        sizePresets = NSSegmentedControl(labels: ["Compact", "Small", "Medium", "Large", "Extra large"], trackingMode: .selectOne, target: self, action: #selector(presetChanged(_:)))
        sizePresets.segmentStyle = .rounded
        sizePresets.controlSize = .small
        sizePresets.setAccessibilityLabel("Item size presets")
        updateSizePreset(size)
        stack.addArrangedSubview(sizePresets)
        let groupingLabel = NSTextField(labelWithString: "Group by")
        let groupingChoice = NSPopUpButton()
        for value in FileBrowser.IconGrouping.allCases {
            groupingChoice.addItem(withTitle: value.title)
            groupingChoice.lastItem?.representedObject = value.rawValue
        }
        groupingChoice.selectItem(at: FileBrowser.IconGrouping.allCases.firstIndex(of: grouping)!)
        groupingChoice.target = self
        groupingChoice.action = #selector(groupingChanged(_:))
        groupingChoice.setAccessibilityLabel("Group by")
        let groupingRow = NSStackView(views: [groupingLabel, groupingChoice])
        groupingRow.spacing = 12
        stack.addArrangedSubview(groupingRow)
        dateUnitChoice = NSPopUpButton()
        for unit in FileGroupDateUnit.allCases {
            dateUnitChoice.addItem(withTitle: unit.title)
            dateUnitChoice.lastItem?.representedObject = unit.rawValue
        }
        dateUnitChoice.selectItem(at: FileGroupDateUnit.allCases.firstIndex(of: dateUnit)!)
        dateUnitChoice.target = self
        dateUnitChoice.action = #selector(dateUnitChanged(_:))
        dateUnitChoice.isEnabled = grouping.isDate
        dateUnitChoice.setAccessibilityLabel("Date unit")
        let dateUnitRow = NSStackView(views: [NSTextField(labelWithString: "Date unit"), dateUnitChoice])
        dateUnitRow.spacing = 12
        stack.addArrangedSubview(dateUnitRow)
        directionChoice = NSPopUpButton()
        directionChoice.addItems(withTitles: ["Ascending", "Descending"])
        directionChoice.selectItem(at: groupDirection == .ascending ? 0 : 1)
        directionChoice.target = self
        directionChoice.action = #selector(directionChanged(_:))
        directionChoice.isEnabled = grouping != .none
        directionChoice.setAccessibilityLabel("Group order")
        let directionRow = NSStackView(views: [NSTextField(labelWithString: "Group order"), directionChoice])
        directionRow.spacing = 12
        stack.addArrangedSubview(directionRow)
        let divider = NSBox(); divider.boxType = .separator
        divider.widthAnchor.constraint(equalToConstant: 292).isActive = true
        stack.addArrangedSubview(divider)
        let options = NSGridView()
        options.rowSpacing = 8
        options.columnSpacing = 12
        for (title, enabled, action) in [
            ("Show hidden files", hidden, #selector(hiddenChanged)),
            ("Show file extensions", extensions, #selector(extensionsChanged)),
            ("Adaptive layout", adaptive, #selector(adaptiveChanged))
        ] {
            let label = NSTextField(labelWithString: title)
            let toggle = NSSwitch()
            toggle.target = self
            toggle.action = action
            toggle.state = enabled ? .on : .off
            toggle.setAccessibilityLabel(title)
            options.addRow(with: [label, toggle])
        }
        options.column(at: 0).width = 230
        options.column(at: 1).xPlacement = .trailing
        stack.addArrangedSubview(options)
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16), stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 16), stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)])
        preferredContentSize = NSSize(width: 350, height: 366 + CGFloat((choices.count + 2) / 3) * 68)
    }
    @objc private func selectLayout(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        displaySelectedLayout(id)
        choose?(id)
    }
    func displaySelectedLayout(_ id: String) {
        selected = id
        for button in layoutButtons { button.state = button.identifier?.rawValue == id ? .on : .off }
    }
    @objc private func groupingChanged(_ sender: NSPopUpButton) {
        guard let raw = sender.selectedItem?.representedObject as? String,
              let value = FileBrowser.IconGrouping(rawValue: raw) else { return }
        grouping = value
        directionChoice.isEnabled = value != .none
        dateUnitChoice.isEnabled = value.isDate
        group?(value)
    }
    @objc private func dateUnitChanged(_ sender: NSPopUpButton) {
        guard grouping.isDate, let raw = sender.selectedItem?.representedObject as? String,
              let unit = FileGroupDateUnit(rawValue: raw) else { return }
        groupDateUnitChanged?(unit)
    }
    @objc private func directionChanged(_ sender: NSPopUpButton) {
        guard grouping != .none else { return }
        groupDirectionChanged?(sender.indexOfSelectedItem == 0 ? .ascending : .descending)
    }
    private static let presetSizes: [Double] = [24, 32, 48, 80, 128]
    private func updateSizePreset(_ value: Double) {
        sizePresets.selectedSegment = Self.presetSizes.enumerated().min { abs($0.element - value) < abs($1.element - value) }!.offset
    }
    @objc private func sizeChanged(_ sender: NSSlider) {
        updateSizePreset(sender.doubleValue)
        resize?(sender.doubleValue)
    }
    @objc private func presetChanged(_ sender: NSSegmentedControl) {
        let value = Self.presetSizes[sender.selectedSegment]
        sizeSlider.doubleValue = value
        resize?(value)
    }
    @objc private func hiddenChanged() { toggleHidden?() }
    @objc private func extensionsChanged() { toggleExtensions?() }
    @objc private func adaptiveChanged() { toggleAdaptive?() }
}

@MainActor
private final class LayoutChoiceButton: NSButton {
    var moveSelection: ((Int) -> Void)?
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123: moveSelection?(-1)
        case 124: moveSelection?(1)
        case 125: moveSelection?(3)
        case 126: moveSelection?(-3)
        default: super.keyDown(with: event)
        }
    }
}
