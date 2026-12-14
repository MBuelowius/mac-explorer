// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

@MainActor
final class FolderAliasesViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let foldersSettingsService: any IFoldersSettingsService
    private var subscription: AnyCancellable?

    private(set) var aliases: [FolderAliasItem] { didSet { propertyChanged.send("Aliases") } }

    var isEmpty: Bool { aliases.isEmpty }

    init(foldersSettingsService: any IFoldersSettingsService = Ioc.default.getRequiredService(IFoldersSettingsService.self)) {
        self.foldersSettingsService = foldersSettingsService
        aliases = foldersSettingsService.folderAliases ?? []
    }

    func startWatching() {
        subscription = foldersSettingsService.propertyChanged.sink { [weak self] key in
            if key == "FolderAliases" { self?.reload() }
        }
        reload()
    }

    func stopWatching() { subscription = nil }

    // FolderAliasItem is a value here, so upstream's reference comparisons compare name and path.
    private static func same(_ a: FolderAliasItem, _ b: FolderAliasItem) -> Bool { a.name == b.name && a.path == b.path }

    func isNameInUse(_ name: String, _ ignoredItem: FolderAliasItem?) -> Bool {
        aliases.contains { alias in
            !(ignoredItem.map { Self.same(alias, $0) } ?? false) && alias.name.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    func add(_ item: FolderAliasItem) {
        aliases.append(item)
        save()
    }

    func replace(_ oldItem: FolderAliasItem, _ newItem: FolderAliasItem) {
        guard let index = aliases.firstIndex(where: { Self.same($0, oldItem) }) else { return }
        aliases[index] = newItem
        save()
    }

    func remove(_ item: FolderAliasItem) {
        guard let index = aliases.firstIndex(where: { Self.same($0, item) }) else { return }
        aliases.remove(at: index)
        save()
    }

    func restoreDefaults() {
        foldersSettingsService.folderAliases = nil
        reload()
    }

    private func save() { foldersSettingsService.folderAliases = aliases }

    private func reload() {
        let stored = foldersSettingsService.folderAliases ?? []
        if !stored.elementsEqual(aliases, by: Self.same) { aliases = stored }
    }
}
