// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import Foundation

// macOS: upstream keeps one view model for every opening of the window and a session flag around each. Here each
// sheet gets its own view model, so its lifetime is the session; changes are kept until Save.
// ponytail: the 250 ms search debounce is left out; filtering a few hundred names per keystroke is instant.
@MainActor
final class ToolbarCustomizationViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    let previewChanged = PassthroughSubject<Void, Never>()
    let closeRequested = PassthroughSubject<Void, Never>()
    private let appearanceSettingsService: any IAppearanceSettingsService
    private let commandManager: any ICommandManager
    private var toolbarItemsByContext: [String: [ToolbarItemDescriptor]] = [:]

    private(set) var toolbarContexts: [ToolbarContextItem] = []
    private(set) var availableToolbarTreeItems: [ToolbarAvailableTreeItem] = []
    var toolbarItems: [ToolbarItemDescriptor] { toolbarItemsByContext[resolveContextId()] ?? [] }
    var alwaysVisibleToolbarItems: [ToolbarItemDescriptor] {
        toolbarItemsByContext[ToolbarDefaultsTemplate.alwaysVisibleContextId] ?? []
    }
    var isSelectedContextAlwaysVisible: Bool { resolveContextId() == ToolbarDefaultsTemplate.alwaysVisibleContextId }
    var selectedToolbarContextId: String? = ToolbarDefaultsTemplate.alwaysVisibleContextId {
        didSet { refreshAvailableAndNotify(notifyPreview: true) }
    }
    private(set) var hasToolbarChanges = false { didSet { propertyChanged.send("HasToolbarChanges") } }
    var searchQuery = "" { didSet { refreshAvailableAndNotify() } }

    init(appearanceSettingsService: any IAppearanceSettingsService = Ioc.default.getRequiredService(IAppearanceSettingsService.self),
         commandManager: any ICommandManager = Ioc.default.getRequiredService(ICommandManager.self)) {
        self.appearanceSettingsService = appearanceSettingsService
        self.commandManager = commandManager
        toolbarContexts = ToolbarItemDescriptor.buildKnownContextIds(commandManager).map {
            ToolbarContextItem(key: $0, value: ToolbarItemDescriptor.getContextDisplayName($0))
        }
        loadToolbarItems()
    }

    private func loadToolbarItems() {
        let saved = appearanceSettingsService.customToolbarItems ?? [:]
        applyItems(saved.isEmpty ? ToolbarDefaultsTemplate.createDefaultItemsByContext()
                   : ToolbarItemDescriptor.normalizeSettingsByContext(toolbarContexts.map(\.key), saved))
    }

    private func applyItems(_ itemsByContext: [(String, [ToolbarItemSettingsEntry])]) {
        toolbarItemsByContext = Dictionary(uniqueKeysWithValues: toolbarContexts.map { ($0.key, []) })
        for (key, entries) in itemsByContext {
            let contextId = ToolbarDefaultsTemplate.normalizeContextId(key)
            toolbarItemsByContext[contextId, default: []] += entries.compactMap { ToolbarItemDescriptor.resolve($0, commandManager, contextId) }
        }
        refreshAvailableAndNotify()
    }

    private func refreshAvailableAndNotify(notifyPreview: Bool = false) {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        let items = ToolbarItemDescriptor.getAvailableItems(resolveContextId(), commandManager)
            .filter { query.isEmpty || $0.extendedDisplayName.localizedCaseInsensitiveContains(query) }
        availableToolbarTreeItems = ToolbarItemDescriptor.buildAvailableTree(items, flat: !query.isEmpty)
        propertyChanged.send("ToolbarItems")
        if notifyPreview { previewChanged.send() }
    }

    // Called for every change to the added items, including their ShowIcon and ShowLabel boxes.
    func trackAndNotify() {
        hasToolbarChanges = true
        previewChanged.send()
    }

    private func saveToolbarItems() {
        appearanceSettingsService.customToolbarItems = Dictionary(uniqueKeysWithValues: toolbarContexts.map { context in
            (context.key, (toolbarItemsByContext[context.key] ?? []).map { $0.toSettingsEntry() })
        })
    }

    func insertAvailableToolbarItemAt(_ source: ToolbarItemDescriptor, _ index: Int) {
        let contextId = resolveContextId()
        guard let clone = ToolbarItemDescriptor.resolve(source.toSettingsEntry(), commandManager, contextId) else { return }
        clone.showLabel = true
        var items = toolbarItemsByContext[contextId] ?? []
        items.insert(clone, at: min(max(index, 0), items.count))
        toolbarItemsByContext[contextId] = items
        propertyChanged.send("ToolbarItems")
        trackAndNotify()
    }

    // macOS: ListView's built-in reordering -> an explicit move the table's drop handler calls.
    func moveToolbarItem(from source: Int, to destination: Int) {
        let contextId = resolveContextId()
        guard var items = toolbarItemsByContext[contextId], items.indices.contains(source) else { return }
        let item = items.remove(at: source)
        items.insert(item, at: min(max(destination > source ? destination - 1 : destination, 0), items.count))
        toolbarItemsByContext[contextId] = items
        propertyChanged.send("ToolbarItems")
        trackAndNotify()
    }

    func removeToolbarItem(_ item: ToolbarItemDescriptor) {
        toolbarItemsByContext[item.contextId]?.removeAll { $0 === item }
        propertyChanged.send("ToolbarItems")
        trackAndNotify()
    }

    func resetToolbar() {
        applyItems(ToolbarDefaultsTemplate.createDefaultItemsByContext())
        trackAndNotify()
    }

    func saveToolbar() {
        saveToolbarItems()
        hasToolbarChanges = false
        closeRequested.send()
    }

    func cancelToolbar() { closeRequested.send() }

    private func resolveContextId() -> String {
        ToolbarDefaultsTemplate.normalizeContextId(selectedToolbarContextId, nullFallback: ToolbarDefaultsTemplate.alwaysVisibleContextId)
    }
}

struct ToolbarContextItem {
    let key: String
    let value: String
}
