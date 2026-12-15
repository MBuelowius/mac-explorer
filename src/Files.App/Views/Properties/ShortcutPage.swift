// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: Windows .lnk and .url shortcuts -> Finder aliases and symbolic links. Arguments, working directory, start
// window and run as administrator have no Mac counterpart, so only the type and destination rows are ported.
extension Properties {
    @MainActor
    final class ShortcutPage: BasePropertiesPage {
        private let shortcutItemPath = NSTextField()

        private var item: ListedItem? {
            (baseProperties as? FileProperties)?.item ?? (baseProperties as? FolderProperties)?.item
        }

        override init(_ parameter: PropertiesPageNavigationParameter) {
            super.init(parameter)
            let vm = viewModel
            let shortcutItemType = PropertiesStyles.propertyValue()
            shortcutItemPath.setAccessibilityLabel("PropertiesShortcutItemPath.Text".getLocalizedResource())
            shortcutItemPath.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let grid = PropertiesStyles.grid([
                [PropertiesStyles.propertyName("PropertiesShortcutItemType.Text"), shortcutItemType],
                [PropertiesStyles.propertyName("PropertiesShortcutItemPath.Text"), shortcutItemPath]
            ])
            let openFileLocation = SettingsCard(header: "OpenFileLocation".getLocalizedResource(), description: nil,
                                                icon: SettingsIcon.symbol("arrow.up.forward.square"), content: nil)
            openFileLocation.onClick = { [weak self] in self?.openFileLocation() }

            fill(with: PropertiesStyles.tab([grid, openFileLocation]))

            PropertiesStyles.observe(self) { [weak self] in
                shortcutItemType.stringValue = vm.shortcutItemType ?? ""
                self?.shortcutItemPath.stringValue = vm.shortcutItemPathEditedValue ?? ""
                self?.shortcutItemPath.isEditable = !vm.isShortcutItemPathReadOnly
                openFileLocation.isHidden = (vm.shortcutItemPath ?? "").isEmpty
            }
        }

        // Opens the destination's folder in a new tab, as upstream does for a folder or file shortcut.
        private func openFileLocation() {
            guard let target = viewModel.shortcutItemPath else { return }
            Task {
                _ = await Ioc.default.getRequiredService(IMultitaskingContext.self).control?
                    .addNewTab((target as NSString).deletingLastPathComponent, select: true)
            }
        }

        // macOS: UpdateShortcutItemProperties rewrites the .lnk -> the alias file gets a new bookmark for the destination.
        override func saveChangesAsync() async -> Bool {
            guard let item, item.isShortcut, !viewModel.isShortcutItemPathReadOnly, let aliasPath = item.itemPath else { return true }
            let target = shortcutItemPath.stringValue
            guard target != viewModel.shortcutItemPath else { return true }
            do {
                let bookmark = try URL(fileURLWithPath: target).bookmarkData(options: .suitableForBookmarkFile)
                try URL.writeBookmarkData(bookmark, to: URL(fileURLWithPath: aliasPath))
                viewModel.shortcutItemPath = target
                viewModel.shortcutItemPathEditedValue = target
                await appInstance.refreshIfNoWatcherExistsAsync()
                return true
            } catch {
                if let window { presentError(error, modalFor: window, delegate: nil, didPresent: nil, contextInfo: nil) }
                return false
            }
        }
    }
}
