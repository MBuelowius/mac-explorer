// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

@MainActor
final class ActionsViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let actionsSettingsService: any IActionsSettingsService
    private let commandManager: any ICommandManager
    private var subscription: AnyCancellable?
    private var isSaving = false

    private(set) var validActionItems: [ModifiableActionItem] = []
    private(set) var allActionItems: [ModifiableActionItem] = []
    private(set) var filteredActionItems: [ModifiableActionItem] = [] { didSet { propertyChanged.send("FilteredActionItems") } }
    var isResetAllConfirmationTeachingTipOpened = false { didSet { propertyChanged.send("IsResetAllConfirmationTeachingTipOpened") } }
    var isAlreadyUsedTeachingTipOpened = false
    var selectedActionItem: ModifiableActionItem?
    private var currentFilterQuery = ""

    init(actionsSettingsService: any IActionsSettingsService = Ioc.default.getRequiredService(IActionsSettingsService.self),
         commandManager: any ICommandManager = Ioc.default.getRequiredService(ICommandManager.self)) {
        self.actionsSettingsService = actionsSettingsService
        self.commandManager = commandManager
        // Upstream reloads only for changes from another instance; the port's event also fires for this page's own writes.
        subscription = actionsSettingsService.propertyChanged.sink { [weak self] key in
            if key == "ActionsV2", self?.isSaving == false { self?.loadAllActions() }
        }
        loadAllActions()
    }

    func loadAllActions() {
        validActionItems = []
        allActionItems = []
        for command in commandManager.all where command.code != .none && command.isAccessibleGlobally {
            let defaultKeyBindings = command.defaultHotKeys
            allActionItems.append(.init(commandCode: command.code, commandLabel: command.label,
                                        commandDescription: command.description, defaultKeyBindings: defaultKeyBindings))
            // Mouse bindings stay hidden, as upstream has no editor for mouse input.
            for keyBinding in command.hotKeys where keyBinding.isVisible && !keyBinding.isNone && keyBinding.key != .none
                && ![.mouse4, .mouse5].contains(keyBinding.key) {
                validActionItems.append(.init(commandCode: command.code, commandLabel: command.label,
                                              commandDescription: command.description, keyBinding: keyBinding,
                                              defaultKeyBindings: defaultKeyBindings, previousKeyBinding: keyBinding,
                                              isDefinedByDefault: defaultKeyBindings.contains(keyBinding)))
            }
        }
        filterItems(currentFilterQuery)
    }

    func addNewKeyBinding() {
        guard let selected = selectedActionItem else { return }
        let newKeyBinding = HotKey.parse(selected.localizedKeyBindingLabel)
        if validActionItems.contains(where: { Self.isSame(newKeyBinding, $0.keyBinding) }) {
            isAlreadyUsedTeachingTipOpened = true
            return
        }

        let code = selected.commandCode.rawValue
        var actions = actionsSettingsService.actionsV2 ?? []
        if !actions.contains(where: { $0.commandCode == code }) {
            // Add default ones to the user setting
            actions += selected.defaultKeyBindings.map { ActionWithParameterItem(commandCode: code, keyBinding: $0.rawLabel) }
        } else {
            // Remove empty one, which was added to hide default ones
            actions.removeAll { $0.commandCode == code && $0.keyBinding.isEmpty }
        }
        actions.append(.init(commandCode: code, keyBinding: newKeyBinding.rawLabel))
        store(actions, for: selected)

        validActionItems.insert(.init(commandCode: selected.commandCode, commandLabel: selected.commandLabel,
                                      commandDescription: selected.commandDescription, keyBinding: newKeyBinding,
                                      defaultKeyBindings: selected.defaultKeyBindings, previousKeyBinding: newKeyBinding), at: 0)
        filterItems(currentFilterQuery)
    }

    func restoreDefaults() {
        isSaving = true
        actionsSettingsService.actionsV2 = nil
        isSaving = false
        isResetAllConfirmationTeachingTipOpened = false
        loadAllActions()
    }

    func save(_ item: ModifiableActionItem) {
        let newKeyBinding = HotKey.parse(item.localizedKeyBindingLabel)
        if Self.isSame(newKeyBinding, item.previousKeyBinding) { return }
        if validActionItems.contains(where: { Self.isSame(newKeyBinding, $0.previousKeyBinding) }) {
            isAlreadyUsedTeachingTipOpened = true
            return
        }

        let code = item.commandCode.rawValue
        var actions = actionsSettingsService.actionsV2 ?? []
        let storedKeyBindings = actions.filter { $0.commandCode == code }
        if item.isDefinedByDefault && storedKeyBindings.isEmpty {
            // Any item related this action has never been customized
            actions += item.defaultKeyBindings.filter { !Self.isSame($0, item.previousKeyBinding) }
                .map { ActionWithParameterItem(commandCode: code, keyBinding: $0.rawLabel) }
            actions.append(.init(commandCode: code, keyBinding: newKeyBinding.rawLabel))
        } else if storedKeyBindings.count == 1 && storedKeyBindings[0].keyBinding.isEmpty {
            actions.removeAll { $0.commandCode == code }
            actions.append(.init(commandCode: code, keyBinding: newKeyBinding.rawLabel))
        } else if let index = actions.firstIndex(where: { $0.commandCode == code && Self.isSame($0.keyBinding, item.previousKeyBinding) }) {
            actions[index].keyBinding = newKeyBinding.rawLabel
        }
        // Updated before store, which marks the rows of this command as default or customized.
        item.previousKeyBinding = newKeyBinding
        item.keyBinding = newKeyBinding
        store(actions, for: item)
        propertyChanged.send("KeyBinding")
    }

    func delete(_ item: ModifiableActionItem) {
        let code = item.commandCode.rawValue
        var actions = actionsSettingsService.actionsV2 ?? []
        if item.isDefinedByDefault && !actions.contains(where: { $0.commandCode == code }) {
            // Any item related this action has never been customized
            let remaining = item.defaultKeyBindings.filter { !Self.isSame($0, item.previousKeyBinding) }
            actions += remaining.map { ActionWithParameterItem(commandCode: code, keyBinding: $0.rawLabel) }
            // If the count of default one(s) is 1, add the empty one to hide the default one
            if remaining.isEmpty { actions.append(.init(commandCode: code, keyBinding: "")) }
        } else {
            // Remove the previous one, which existed in the user setting
            actions.removeAll { $0.commandCode == code && Self.isSame($0.keyBinding, item.previousKeyBinding) }
            // If the last one is about to be removed, add the empty one to hide the default ones
            if !actions.contains(where: { $0.commandCode == code }) && !item.defaultKeyBindings.isEmpty {
                actions.append(.init(commandCode: code, keyBinding: ""))
            }
        }
        store(actions, for: item)
        validActionItems.removeAll { $0 === item }
        filterItems(currentFilterQuery)
    }

    func filterItems(_ query: String) {
        currentFilterQuery = query
        filteredActionItems = query.isEmpty ? validActionItems : validActionItems.filter {
            $0.commandLabel.localizedCaseInsensitiveContains(query) || $0.commandDescription.localizedCaseInsensitiveContains(query)
        }
    }

    // macOS: CommandManager reads ActionsV2 as raw labels ("Ctrl+Shift+N"), which differ from the localized labels
    // ("Shift+Cmd+N") upstream compares against, so stored bindings are matched by key and modifiers instead.
    private static func isSame(_ stored: String, _ hotKey: HotKey) -> Bool {
        isSame(HotKey.parse(stored, localized: false), hotKey)
    }

    private static func isSame(_ lhs: HotKey, _ rhs: HotKey) -> Bool {
        lhs.key == rhs.key && lhs.modifier == rhs.modifier
    }

    // Upstream compares a snapshot taken before the edit; the stored list after it is what has to match the defaults.
    private func store(_ actions: [ActionWithParameterItem], for item: ModifiableActionItem) {
        let code = item.commandCode.rawValue
        var actions = actions
        // If the existing ones in the user setting are all default ones, delete them
        if actions.filter({ $0.commandCode == code }).map(\.keyBinding) == item.defaultKeyBindings.map(\.rawLabel) {
            actions.removeAll { $0.commandCode == code }
        }
        isSaving = true
        actionsSettingsService.actionsV2 = actions
        isSaving = false
        // Set as customized
        for action in validActionItems where action.commandCode == item.commandCode {
            action.isDefinedByDefault = item.defaultKeyBindings.contains(action.keyBinding)
        }
    }
}
