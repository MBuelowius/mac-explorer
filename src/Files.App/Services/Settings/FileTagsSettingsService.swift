// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesShared
import Foundation
import Observation

@MainActor
final class FileTagsSettingsService: BaseJsonSettings, IFileTagsSettingsService, Observable {
    private let observation = ObservationRegistrar()
    let onSettingImportedEvent = PassthroughSubject<Void, Never>()
    let onTagsUpdated = PassthroughSubject<Void, Never>()

    private static var defaultFileTags: [TagViewModel] {
        NSWorkspace.shared.fileLabels.dropFirst().enumerated().compactMap { offset, name in
            guard !name.isEmpty, FileTagsHelper.finderLabelColors.indices.contains(offset) else { return nil }
            return TagViewModel(name: name, color: FileTagsHelper.color(forFinderLabel: offset + 1), uid: "finder-label-\(offset + 1)")
        }
    }

    static var legacyDefaults: [TagViewModel] {
        [
            TagViewModel(name: "Home", color: "#0072BD", uid: "f7e0e137-2eb5-4fa4-a50d-ddd65df17c34"),
            TagViewModel(name: "Work", color: "#D95319", uid: "c84a8131-c4de-47d9-9440-26e859d14b3d"),
            TagViewModel(name: "Photos", color: "#EDB120", uid: "d4b8d4bd-ceaf-4e58-ac61-a185fcf96c5d"),
            TagViewModel(name: "Important", color: "#77AC30", uid: "79376daf-c44a-4fe4-aa3b-8b30baea453e")
        ]
    }
    private let logger = FileLoggerProvider().createLogger("FileTags")

    init(directory: URL) {
        super.init(database: ServerSettingsDatabase(fileName: "filetags.json", directory: directory))
    }

    var fileTagList: [TagViewModel] {
        get {
            observation.access(self, keyPath: \.fileTagList)
            let tags = get(Self.defaultFileTags, key: "FileTagList").filter { $0.name != nil }
            for tag in tags {
                // macOS: Windows.UI.Color.ToString -> uppercase ARGB hex stored with the original JSON field.
                let digits = tag.color.dropFirst()
                let isHexColor = tag.color.hasPrefix("#") && (digits.count == 6 || digits.count == 8)
                if isHexColor, let value = UInt32(digits, radix: 16) {
                    tag.color = String(format: "#%08X", digits.count == 6 ? value | 0xFF000000 : value)
                } else {
                    tag.color = "#FF9EA3A1"
                }
            }
            let legacy = Self.legacyDefaults
            let isLegacyDefault = tags.count == legacy.count && zip(tags, legacy).allSatisfy { tag, original in
                tag.uid == original.uid && tag.name == original.name && tag.color == "#FF" + original.color.dropFirst()
            }
            return isLegacyDefault ? Self.defaultFileTags : tags
        }
        set {
            if !set(newValue, key: "FileTagList") { onTagsUpdated.send(()) }
        }
    }

    override func onSharedSettingChanged(_ name: String) {
        if name == "FileTagList" {
            observation.withMutation(of: self, keyPath: \.fileTagList) {}
            onTagsUpdated.send(())
        }
    }

    func getTagById(_ uid: String) -> TagViewModel? {
        var tags = fileTagList
        let needsRepair = tags.contains { $0.uid == nil }
        if needsRepair {
            logger.warning("Tags file is invalid, regenerate")
            tags = Self.defaultFileTags
        }

        let tag = tags.first { $0.uid == uid } ?? Self.legacyDefaults.first { $0.uid == uid }
        let discoveredTag = tag == nil && !uid.isEmpty
            ? TagViewModel(name: "Unknown".getLocalizedResource(), color: "#9ea3a1", uid: uid)
            : nil

        if needsRepair || discoveredTag != nil {
            // macOS: the WinUI dispatcher defers updates past bindings -> a main-actor task.
            Task { [weak self] in
                guard let self else { return }
                var current = fileTagList
                if current.contains(where: { $0.uid == nil }) {
                    current = Self.defaultFileTags
                } else if discoveredTag == nil || current.contains(where: { $0.uid == uid }) {
                    return
                }
                if let discoveredTag, !current.contains(where: { $0.uid == uid }) {
                    current.append(discoveredTag)
                }
                fileTagList = current
            }
        }
        return tag ?? discoveredTag
    }

    func getTagsByIds(_ uids: [String]?) -> [TagViewModel]? {
        guard let uids, !uids.isEmpty else { return nil }
        let order = fileTagList.map(\.uid)
        return uids.compactMap { getTagById($0) }.sorted {
            (order.firstIndex(of: $0.uid) ?? Int.max) < (order.firstIndex(of: $1.uid) ?? Int.max)
        }
    }

    func getTagsByName(_ tagName: String) -> [TagViewModel] {
        fileTagList.filter { $0.name?.caseInsensitiveCompare(tagName) == .orderedSame }
    }

    func createNewTag(_ newTagName: String, color: String) {
        fileTagList.append(TagViewModel(name: newTagName, color: color, uid: UUID().uuidString.lowercased()))
    }

    func editTag(_ uid: String, name: String, color: String) {
        var tags = fileTagList
        guard let index = tags.firstIndex(where: { $0.uid == uid }) else { return }
        tags[index] = TagViewModel(name: name, color: color, uid: uid)
        fileTagList = tags
    }

    func deleteTag(_ uid: String) {
        var tags = fileTagList
        guard let index = tags.firstIndex(where: { $0.uid == uid }) else { return }
        tags.remove(at: index)
        fileTagList = tags
    }

    override func importSettings(_ input: Any) -> Bool {
        let tags: [TagViewModel]?
        switch input {
        case let json as String:
            guard let settings = try? jsonSettingsSerializer.deserializeFromJson([String: [TagViewModel]?].self, json) else {
                return false
            }
            tags = settings["FileTagList"] ?? nil
        case let imported as [TagViewModel]:
            tags = imported
        default:
            return false
        }
        if let tags {
            fileTagList = tags
            guard let encoded = try? jsonSettingsSerializer.serializeToElement(tags),
                  jsonSettingsDatabase.exportSettings()["FileTagList"] == encoded else { return false }
        } else {
            _ = fileTagList
        }
        guard flushSettings() else { return false }
        onSettingImportedEvent.send(())
        return true
    }

    override func exportSettings() -> Any {
        guard let tags = try? jsonSettingsSerializer.serializeToElement(fileTagList),
              let data = try? jsonSettingsSerializer.encodeObject(["FileTagList": tags]) else { return false }
        return String(decoding: data, as: UTF8.self)
    }
}
