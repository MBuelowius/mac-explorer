// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class DecompressArchiveDialogViewModel {
    private let generalSettingsService = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    private let archive: String

    // macOS: BaseStorageFolder -> the path the user picked with Browse; nil when the path was typed.
    private(set) var destinationFolder: String?
    var destinationFolderPath: String

    var isDestinationPathValid: Bool {
        let parentDir = (destinationFolderPath as NSString).deletingLastPathComponent
        var isDirectory: ObjCBool = false
        return destinationFolderPath.hasPrefix("/") && !parentDir.isEmpty
            && FileManager.default.fileExists(atPath: parentDir, isDirectory: &isDirectory) && isDirectory.boolValue
            && FilesystemHelpers.isValidForFilename((destinationFolderPath as NSString).lastPathComponent)
    }

    var openDestinationFolderOnCompletion = false
    var isArchiveEncrypted = false
    var isArchiveEncodingUndetermined = false
    var detectedEncoding: String? {
        didSet { refreshEncodingOptions() }
    }
    var showPathSelection = false
    var password: String?
    private(set) var encodingOptions = EncodingItem.defaults
    var selectedEncoding: EncodingItem
    // macOS: UpdateSuggestions' prefix filter -> the combo box's own completion over the same list.
    var previousExtractionLocations: [String] { generalSettingsService.previousArchiveExtractionLocations ?? [] }

    init(_ archive: String) {
        self.archive = archive
        destinationFolderPath = (archive as NSString).deletingPathExtension
        selectedEncoding = encodingOptions[0]
    }

    // macOS: ICommonDialogService.Open_FileOpenDialog -> NSOpenPanel, the system folder picker.
    func selectDestination() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: (archive as NSString).deletingLastPathComponent)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        destinationFolder = url.path
        destinationFolderPath = url.path
    }

    private func refreshEncodingOptions() {
        encodingOptions = detectedEncoding.map { code in
            [EncodingItem(code: code, name: "EncodingDetected".getLocalizedFormatResource(EncodingItem(code).name))]
                + EncodingItem.defaults
        } ?? EncodingItem.defaults
        selectedEncoding = encodingOptions[0]
    }
}
