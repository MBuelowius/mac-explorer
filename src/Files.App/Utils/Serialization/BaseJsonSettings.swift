// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
class BaseJsonSettings: ISettingsSharingContext {
    let onSettingChangedEvent = PassthroughSubject<SettingChangedEventArgs, Never>()
    let jsonSettingsDatabase: any IJsonSettingsDatabase
    let jsonSettingsSerializer = DefaultJsonSettingsSerializer()

    private var sharingContext: (any ISettingsSharingContext)?
    private var changeSubscription: AnyCancellable?

    var instance: BaseJsonSettings { self }
    var isAvailable: Bool { true }

    init(database: ServerSettingsDatabase) {
        jsonSettingsDatabase = database
        changeSubscription = database.changed.sink { [weak self] change in
            self?.onSharedSettingChanged(change.settingName)
            self?.raiseOnSettingChangedEvent(change)
        }
    }

    init(sharingContext: any ISettingsSharingContext) {
        jsonSettingsDatabase = sharingContext.instance.jsonSettingsDatabase
        self.sharingContext = sharingContext
        changeSubscription = sharingContext.instance.onSettingChangedEvent.sink { [weak self] change in
            if change.newValue is JSONElement || change.newValue == nil {
                self?.onSharedSettingChanged(change.settingName)
            }
        }
    }

    func getSharingContext() -> any ISettingsSharingContext {
        sharingContext ?? self
    }

    @discardableResult
    func flushSettings() -> Bool {
        jsonSettingsDatabase.flushSettings()
    }

    func exportSettings() -> Any {
        jsonSettingsDatabase.exportSettings()
    }

    @discardableResult
    func importSettings(_ input: Any) -> Bool {
        guard let values = input as? [String: JSONElement] else { return false }
        let previous = jsonSettingsDatabase.exportSettings()
        guard jsonSettingsDatabase.importSettings(values) else { return false }
        for key in Set(previous.keys).union(values.keys) where previous[key] != values[key] {
            onSharedSettingChanged(key)
            raiseOnSettingChangedEvent(SettingChangedEventArgs(settingName: key, newValue: values[key]))
        }
        return true
    }

    func get<Value: Codable>(_ defaultValue: @autoclosure () -> Value, key: String) -> Value {
        jsonSettingsDatabase.getValue(key, defaultValue: defaultValue)
    }

    @discardableResult
    func set<Value: Encodable>(_ value: Value, key: String) -> Bool {
        guard jsonSettingsDatabase.setValue(key, value) else { return false }
        raiseOnSettingChangedEvent(SettingChangedEventArgs(settingName: key, newValue: value))
        onSharedSettingChanged(key)
        return true
    }

    func onSharedSettingChanged(_ name: String) {}

    func raiseOnSettingChangedEvent(_ change: SettingChangedEventArgs) {
        onSettingChangedEvent.send(change)
        sharingContext?.instance.raiseOnSettingChangedEvent(change)
    }
}
