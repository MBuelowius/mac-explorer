// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

protocol IStorageItem: Sendable {
    var storable: MacOSStorable? { get }
    var path: String { get }
    var name: String { get }
    var displayType: String { get }
    var attributes: MacOSStorable.Attributes { get }
    var basicProperties: BaseBasicProperties { get }
}

extension IStorageItem {
    var path: String { storable?.id ?? "" }
    var url: URL? { path.isEmpty ? nil : URL(fileURLWithPath: path) }
    var name: String { storable?.name ?? "" }
    var displayName: String { storable?.displayName ?? name }
    var dateCreated: Date? { basicProperties.dateCreated }
    var folderRelativeId: String { name }
    var attributes: MacOSStorable.Attributes { storable?.attributes ?? .init() }
    var basicProperties: BaseBasicProperties {
        .init(
            size: attributes.isDirectory ? nil : storable?.size,
            dateCreated: storable?.dateCreated, dateModified: storable?.dateModified, dateAccessed: storable?.dateAccessed
        )
    }
    var properties: (any BaseStorageItemExtraProperties)? { url.map(BaseBasicStorageItemExtraProperties.init) }

    func isOfType(_ type: StorageItemTypes) -> Bool { attributes.isDirectory == (type == .folder) }

    func isEqual(_ other: any IStorageItem) -> Bool {
        !path.isEmpty && path == other.path
    }

    func getBasicPropertiesAsync() async throws -> BaseBasicProperties {
        try Task.checkCancellation()
        return basicProperties
    }

    func getParentAsync() async throws -> SystemStorageFolder? {
        guard let parent = try await storable?.getParentAsync() as? MacOSFolder else { return nil }
        return SystemStorageFolder(parent)
    }

    // macOS: WinRT DeleteAsync and Recycle Bin -> FileManager removal and Trash.
    @concurrent
    func deleteAsync(permanently: Bool = false) async throws {
        guard let storable else { throw CocoaError(.featureUnsupported) }
        try Task.checkCancellation()
        if permanently {
            try FileManager.default.removeItem(at: storable.url)
        } else {
            try FileManager.default.trashItem(at: storable.url, resultingItemURL: nil)
        }
    }
}

struct VirtualStorageItem: IStorageItem {
    let path: String
    let name: String
    let displayType: String
    let attributes: MacOSStorable.Attributes
    let basicProperties: BaseBasicProperties
    var storable: MacOSStorable? { nil }

    @MainActor
    static func fromListedItem(_ item: ListedItem) -> VirtualStorageItem? {
        guard let path = item.itemPath, let name = item.itemNameRaw else { return nil }
        return VirtualStorageItem(
            path: path, name: name, displayType: item.itemType ?? "",
            attributes: .init(
                isDirectory: item.isFolder, isHidden: item.isHiddenItem, isPackage: item.isPackage,
                isAlias: item.isAlias, isSymbolicLink: item.isSymbolicLink, tags: item.fileTags.map(FileTagsHelper.name), isVolume: item.isDriveRoot
            ),
            basicProperties: .init(
                size: item.isFolder ? nil : item.fileSizeBytes, dateCreated: item.itemDateCreatedReal,
                dateModified: item.itemDateModifiedReal, dateAccessed: item.itemDateAccessedReal
            )
        )
    }

    // macOS: Win32 FindFirstFileEx for a known path -> a URL resource snapshot.
    static func fromPath(_ path: String) async throws -> VirtualStorageItem? {
        guard let item = try await MacOSStorable.tryParse(URL(fileURLWithPath: path)) else { return nil }
        return VirtualStorageItem(
            path: item.id, name: item.name, displayType: item.displayType ?? "", attributes: item.attributes,
            basicProperties: .init(
                size: item.attributes.isDirectory ? nil : item.size, dateCreated: item.dateCreated,
                dateModified: item.dateModified, dateAccessed: item.dateAccessed
            )
        )
    }
}
