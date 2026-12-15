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
        let tags = Ioc.default.getRequiredService(IFileTagsSettingsService.self).fileTagList.filter { $0.name != nil }
        let handler = FileTagsContextMenu(selectedItems, tags: tags, page: page)
        return tags.enumerated().map { index, tag in
            let item = NSMenuItem(title: tag.name ?? "", action: #selector(toggle(_:)), keyEquivalent: "")
            item.target = handler
            // NSMenuItem holds its target weakly; the represented object keeps the handler alive with the menu.
            item.representedObject = handler
            item.tag = index
            item.state = isCommon(tag, in: selectedItems) ? .on : .off
            item.setVisibleImage(NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [tag.displayColor])))
            return item
        }
    }

    static func isCommon(_ tag: TagViewModel, in items: [ListedItem]) -> Bool {
        guard let name = tag.name else { return false }
        return items.allSatisfy { $0.fileTags.contains { FileTagsHelper.isSameTag($0, name) } }
    }

    static func toggled(_ tags: [String], _ tag: TagViewModel, add: Bool) -> [String] {
        guard let name = tag.name else { return tags }
        let others = tags.filter { !FileTagsHelper.isSameTag($0, name) }
        if !add { return others }
        return others.count == tags.count ? tags + [FileTagsHelper.finderTag(tag)] : tags
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        let tag = tags[sender.tag]
        let add = sender.state == .off
        let page = page
        Task {
            do {
                for item in selectedItems { try await item.setFileTagsAsync(Self.toggled(item.fileTags, tag, add: add)) }
            } catch {
                FileLoggerProvider().createLogger("FileTags").error("Could not update file tags")
            }
            await page?.refreshTagGroups()
        }
    }
}

extension TagViewModel {
    var displayColor: NSColor {
        let hex = color.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        return UInt32(hex, radix: 16).map { NSColor(argb: hex.count == 6 ? $0 | 0xFF000000 : $0) } ?? .secondaryLabelColor
    }
}
