// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
enum SecurityAdvancedAccessControlItemFactory {
    // Returned list will be shown in an ACE item in security advanced page
    static func initialize(_ current: AccessControlEntry, _ isAdvanced: Bool, _ isFolder: Bool) -> [AccessMaskItem] {
        func item(_ mask: AccessMaskFlags, _ key: String) -> AccessMaskItem {
            AccessMaskItem(current, mask, key.getLocalizedResource())
        }
        guard isAdvanced else {
            var accessControls = [
                item(.fullControl, "SecurityFullControlLabel.Text"),
                item(.modify, "Modify"),
                item(.readAndExecute, "SecurityReadAndExecuteLabel.Text"),
                item(.listDirectory, "SecurityListDirectoryLabel.Text"),
                item(.read, "SecurityReadLabel.Text"),
                item(.write, "Write"),
                AccessMaskItem(current, .null, "SecuritySpecialLabelText".getLocalizedResource())
            ]
            if !isFolder { accessControls.removeAll { $0.accessMask == .listDirectory } }
            return accessControls
        }
        let accessControls: [(AccessMaskFlags, String)] = [
            (.fullControl, "SecurityFullControlLabel.Text"),
            (.traverse, "SecurityTraverseLabelText"),
            (.executeFile, "SecurityExecuteFileLabelText"),
            (.listDirectory, "SecurityListDirectoryLabel.Text"),
            (.readData, "SecurityReadDataLabelText"),
            (.readAttributes, "SecurityReadAttributesLabelText"),
            (.readExtendedAttributes, "SecurityReadExtendedAttributesLabelText"),
            (.createFiles, "SecurityCreateFilesLabelText"),
            (.createDirectories, "SecurityCreateDirectoriesLabelText"),
            (.writeData, "SecurityWriteDataLabelText"),
            (.appendData, "SecurityAppendDataLabelText"),
            (.writeAttributes, "SecurityWriteAttributesLabelText"),
            (.writeExtendedAttributes, "SecurityWriteExtendedAttributesLabelText"),
            (.deleteSubdirectoriesAndFiles, "SecurityDeleteSubdirectoriesAndFilesLabelText"),
            (.delete, "Delete"),
            (.readPermissions, "SecurityReadPermissionsLabelText"),
            (.changePermissions, "SecurityChangePermissionsLabelText"),
            (.takeOwnership, "SecurityTakeOwnershipLabelText")
        ]
        // Folder and file permissions share bits (Traverse is ExecuteFile), so upstream's filter by mask removed both
        // names; filtering by name keeps the one that fits.
        let removed: Set<String> = isFolder
            ? ["SecurityExecuteFileLabelText", "SecurityReadDataLabelText", "SecurityWriteDataLabelText", "SecurityAppendDataLabelText"]
            : ["SecurityTraverseLabelText", "SecurityListDirectoryLabel.Text", "SecurityCreateFilesLabelText",
               "SecurityCreateDirectoriesLabelText", "SecurityDeleteSubdirectoriesAndFilesLabelText"]
        return accessControls.filter { !removed.contains($0.1) }.map { item($0.0, $0.1) }
    }
}
