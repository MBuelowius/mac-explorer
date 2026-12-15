// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: the ContentDialog with its private DialogViewModel -> an NSAlert sheet whose controls write the same
// GeneralSettingsService options. Dictionary size, word size and CPU threads are left out because bsdtar has no
// such options (#24); encryption is offered for zip only, which is all libarchive can encrypt (#23).
@MainActor
final class CreateArchiveDialog {
    private let generalSettingsService = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    private let alert = NSAlert()
    private var observers: [TextChangeObserver] = []

    private(set) var canCreate = false
    var fileName = ""
    private(set) var password = ""
    var fileFormat: ArchiveFormats { generalSettingsService.archiveFormatsOption }
    var compressionLevel: ArchiveCompressionLevels { generalSettingsService.archiveCompressionLevelsOption }
    var splittingSize: ArchiveSplittingSizes { generalSettingsService.archiveSplittingSizesOption }
    var dictionarySize: ArchiveDictionarySizes { generalSettingsService.archiveDictionarySizesOption }
    var wordSize: ArchiveWordSizes { generalSettingsService.archiveWordSizesOption }
    let cpuThreads = ProcessInfo.processInfo.activeProcessorCount

    private static let fileFormats: [(ArchiveFormats, String)] = [(.zip, ".zip"), (.sevenZip, ".7z")]
    private static let compressionLevels: [(ArchiveCompressionLevels, String)] = [
        (.ultra, "CompressionLevelUltra"), (.high, "CompressionLevelHigh"), (.normal, "CompressionLevelNormal"),
        (.low, "CompressionLevelLow"), (.fast, "CompressionLevelFast"), (.none, "CompressionLevelNone")
    ]
    private static let splittingSizes: [(ArchiveSplittingSizes, Int64, String?)] = [
        (.none, 0, "DoNotSplit"), (.mo10, 10, nil), (.mo100, 100, nil), (.cd650, 650, "CD"), (.cd700, 700, "CD"),
        (.mo1024, 1024, nil), (.mo2048, 2048, nil), (.fat4092, 4092, "FAT"), (.dvd4480, 4480, "DVD"),
        (.mo5120, 5120, nil), (.dvd8128, 8128, "DVD"), (.bd23040, 23040, "Bluray")
    ]

    func showAsync() async -> DialogResult {
        alert.messageText = "CreateArchive".getLocalizedResource()
        let nameField = NSTextField(string: fileName)
        nameField.placeholderString = "EnterName".getLocalizedResource()
        let nameWarning = NSTextField(labelWithString: "InvalidFilename.Text".getLocalizedResource())
        nameWarning.textColor = .systemRed
        nameWarning.font = .preferredFont(forTextStyle: .caption1)
        let formatPopup = NSPopUpButton()
        formatPopup.addItems(withTitles: Self.fileFormats.map(\.1))
        formatPopup.selectItem(at: Self.fileFormats.firstIndex { $0.0 == fileFormat } ?? 0)
        let levelPopup = NSPopUpButton()
        levelPopup.addItems(withTitles: Self.compressionLevels.map { $0.1.getLocalizedResource() })
        levelPopup.selectItem(at: Self.compressionLevels.firstIndex { $0.0 == compressionLevel } ?? 2)
        let splitPopup = NSPopUpButton()
        for (_, megaBytes, label) in Self.splittingSizes {
            let size = ByteCountFormatter.string(fromByteCount: megaBytes << 20, countStyle: .binary)
            let title = megaBytes == 0 ? label!.getLocalizedResource() : label.map { "\(size) - \($0.getLocalizedResource())" } ?? size
            splitPopup.addItem(withTitle: title)
        }
        splitPopup.selectItem(at: Self.splittingSizes.firstIndex { $0.0 == splittingSize } ?? 0)
        let encryptionCheckBox = NSButton(checkboxWithTitle: "Encryption".getLocalizedResource(), target: nil, action: nil)
        let passwordField = NSSecureTextField()
        passwordField.placeholderString = "Password".getLocalizedResource()

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Name".getLocalizedResource()), nameField],
            [NSGridCell.emptyContentView, nameWarning],
            [NSTextField(labelWithString: "Format".getLocalizedResource()), formatPopup],
            [NSTextField(labelWithString: "CompressionLevel".getLocalizedResource()), levelPopup],
            [NSTextField(labelWithString: "SplittingSize".getLocalizedResource()), splitPopup],
            [encryptionCheckBox, passwordField]
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.column(at: 1).width = 240
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid
        let createButton = alert.addButton(withTitle: "Create".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource()).keyEquivalent = "\u{1b}"

        let update = { [unowned self] in
            fileName = nameField.stringValue
            let isZip = Self.fileFormats[formatPopup.indexOfSelectedItem].0 == .zip
            nameWarning.isHidden = fileName.isEmpty || FilesystemHelpers.isValidForFilename(fileName)
            splitPopup.isEnabled = !isZip
            encryptionCheckBox.isEnabled = isZip
            passwordField.isEnabled = isZip && encryptionCheckBox.state == .on
            createButton.isEnabled = FilesystemHelpers.isValidForFilename(fileName)
                && (!passwordField.isEnabled || !passwordField.stringValue.isEmpty)
        }
        observers = [nameField, formatPopup, encryptionCheckBox, passwordField].map { TextChangeObserver($0, update) }
        update()
        alert.window.initialFirstResponder = nameField

        guard await DialogDisplayHelper.showAsync(alert) == .alertFirstButtonReturn else { return .none }
        canCreate = true
        password = passwordField.isEnabled ? passwordField.stringValue : ""
        generalSettingsService.archiveFormatsOption = Self.fileFormats[formatPopup.indexOfSelectedItem].0
        generalSettingsService.archiveCompressionLevelsOption = Self.compressionLevels[levelPopup.indexOfSelectedItem].0
        generalSettingsService.archiveSplittingSizesOption = Self.splittingSizes[splitPopup.indexOfSelectedItem].0
        return .primary
    }
}
