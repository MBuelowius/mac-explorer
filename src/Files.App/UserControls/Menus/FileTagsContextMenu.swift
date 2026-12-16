// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls
import FilesShared

// macOS: WinUI MenuFlyout of toggle items -> NSMenu items with checkmarks, placed in the item context menu as Finder does.
@MainActor
final class FileTagsContextMenu: NSObject {
    private let selectedItems: [ListedItem]
    private let tags: [TagViewModel]
    private weak var page: BaseShellPage?

    private init(_ selectedItems: [ListedItem], tags: [TagViewModel], page: BaseShellPage?) {
        self.selectedItems = selectedItems
        self.tags = tags
        self.page = page
    }

    static func items(_ selectedItems: [ListedItem], page: BaseShellPage?) -> [NSMenuItem] {
        guard !selectedItems.isEmpty, let page, ![.recycleBin, .home, .none].contains(page.pageType) else { return [] }
        let definitions = Ioc.default.getRequiredService(IFileTagsSettingsService.self).fileTagList
        let tags = menuTags(definitions: definitions, attached: selectedItems.flatMap(\.fileTags))
        let handler = FileTagsContextMenu(selectedItems, tags: tags, page: page)
        return tags.enumerated().map { index, tag in
            let item = NSMenuItem(title: tag.name ?? "", action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = handler
            // NSMenuItem holds its target weakly; the represented object keeps the handler alive with the menu.
            item.representedObject = handler
            item.tag = index
            let count = selectedItems.count { item in item.fileTags.contains { FileTagsHelper.isSameTag($0, tag.name ?? "") } }
            item.state = count == selectedItems.count ? .on : count == 0 ? .off : .mixed
            let symbol = FileTagsHelper.finderLabel(forColor: tag.color) == 0 ? "circle" : "circle.fill"
            item.setVisibleImage(NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [tag.displayColor])))
            return item
        }
    }

    static func menuTags(definitions: [TagViewModel], attached: [String]) -> [TagViewModel] {
        var seen = Set<String>()
        let native = FileTagsHelper.tagViewModels(attached, definitions: definitions)
        return (native + definitions).filter {
            guard let name = $0.name, !name.isEmpty else { return false }
            return seen.insert(name.lowercased()).inserted
        }
    }

    static func toggled(_ tags: [String], _ tag: TagViewModel, add: Bool) -> [String] {
        guard let name = tag.name else { return tags }
        let others = tags.filter { !FileTagsHelper.isSameTag($0, name) }
        if !add { return others }
        return others.count == tags.count ? tags + [FileTagsHelper.finderTag(tag)] : tags
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        let tag = tags[sender.tag]
        let add = sender.state != .on
        let page = page
        Task {
            do {
                for item in selectedItems {
                    let current = try FileTagsHelper.readFileTag(item.getRequiredPath())
                    try await item.setFileTagsAsync(Self.toggled(current, tag, add: add))
                }
            } catch {
                FileLoggerProvider().createLogger("FileTags").error("Could not update file tags")
            }
            await page?.refreshTagGroups()
        }
    }
}

extension TagViewModel {
    var displayColor: NSColor {
        let label = FileTagsHelper.finderLabel(forColor: color)
        let colors = NSWorkspace.shared.fileLabelColors
        return label > 0 && colors.indices.contains(label) ? colors[label] : .secondaryLabelColor
    }
}
