// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
protocol IFoldersSettingsService: IBaseSettingsService, Observable {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var showHiddenItems: Bool { get set }
    var showProtectedSystemFiles: Bool { get set }
    var areAlternateStreamsVisible: Bool { get set }
    var showDotFiles: Bool { get set }
    var openFilesWithSingleClick: SingleClickOpenMode { get set }
    var openFoldersWithSingleClick: SingleClickOpenMode { get set }
    var openFoldersInColumnsViewWithSingleClick: SingleClickOpenMode { get set }
    var openFoldersInNewTab: Bool { get set }
    var calculateFolderSizes: Bool { get set }
    var scrollToPreviousFolderWhenNavigatingUp: Bool { get set }
    var showFileExtensions: Bool { get set }
    var showThumbnails: Bool { get set }
    var deleteConfirmationPolicy: DeleteConfirmationPolicies { get set }
    var selectFilesOnHover: Bool { get set }
    var doubleClickToGoUp: Bool { get set }
    var showFileExtensionWarning: Bool { get set }
    var showCheckboxesWhenSelectingItems: Bool { get set }
    var sizeUnitFormat: SizeUnitTypes { get set }
    var folderAliases: [FolderAliasItem]? { get set }
}
