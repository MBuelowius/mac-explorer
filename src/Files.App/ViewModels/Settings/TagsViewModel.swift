// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Combine

@MainActor
final class TagsViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let fileTagsSettingsService: any IFileTagsSettingsService
    private let retagFiles: @MainActor (_ oldName: String, _ newTag: String?) -> Void
    private var subscription: AnyCancellable?

    var isCreatingNewTag = false { didSet { propertyChanged.send("IsCreatingNewTag") } }
    private(set) var tags: [ListedTagViewModel] = []
    let newTag = NewTagViewModel()
    // Upstream keeps this in the page's code-behind; here the view model owns it so editing is testable.
    private(set) var editingTag: ListedTagViewModel?

    // macOS: a file's tags are its Finder tags stored by name (see FileTagsService), so the files carrying a renamed,
    // recoloured or deleted tag are rewritten too, as Finder's own Rename Tag and Delete Tag do.
    init(fileTagsSettingsService: any IFileTagsSettingsService = Ioc.default.getRequiredService(IFileTagsSettingsService.self),
         retagFiles: @escaping @MainActor (_ oldName: String, _ newTag: String?) -> Void = { @MainActor oldName, newTag in
             let service = Ioc.default.getRequiredService(IFileTagsService.self)
             Task { await service.retagFilesAsync(oldName, newTag) }
         }) {
        self.fileTagsSettingsService = fileTagsSettingsService
        self.retagFiles = retagFiles
        // Upstream defers this refresh past ListView reorder events; with no drag reordering it can run at once.
        subscription = fileTagsSettingsService.onTagsUpdated.sink { [weak self] in
            self?.updateTags(fileTagsSettingsService.fileTagList)
        }
        updateTags(fileTagsSettingsService.fileTagList)
    }

    // Keeps the row of each tag by UID so a refresh does not end an edit in progress.
    func updateTags(_ list: [TagViewModel]) {
        if let editingTag, !list.contains(where: { $0.uid == editingTag.tag.uid }) { closeEdit() }
        tags = list.map { tag in
            let item = tags.first { $0.tag.uid == tag.uid } ?? ListedTagViewModel(tag)
            item.tag = tag
            if !item.isEditing { item.newColor = tag.color }
            return item
        }
        propertyChanged.send("Tags")
    }

    func addTag() {
        newTag.reset()
        isCreatingNewTag = true
    }

    func saveNewTag() {
        isCreatingNewTag = false
        fileTagsSettingsService.createNewTag(newTag.name, color: newTag.color)
    }

    func cancelNewTag() { isCreatingNewTag = false }

    func editExistingTag(_ item: ListedTagViewModel, _ newName: String, _ color: String) {
        guard let uid = item.tag.uid else { return }
        let oldName = item.tag.name ?? ""
        let oldLabel = FileTagsHelper.finderLabel(forColor: item.tag.color)
        fileTagsSettingsService.editTag(uid, name: newName, color: color)
        let edited = TagViewModel(name: newName, color: color, uid: uid)
        if oldName != newName || oldLabel != FileTagsHelper.finderLabel(forColor: color) {
            retagFiles(oldName, FileTagsHelper.finderTag(edited))
        }
    }

    func deleteExistingTag(_ item: ListedTagViewModel) {
        guard let uid = item.tag.uid else { return }
        fileTagsSettingsService.deleteTag(uid)
        if let name = item.tag.name { retagFiles(name, nil) }
    }

    // The page's code-behind handlers, kept here as plain methods.

    func beginEdit(_ item: ListedTagViewModel) {
        closeEdit()
        editingTag = item
        item.newColor = item.tag.color
        item.newName = item.tag.name
        item.isEditing = true
        propertyChanged.send("EditingTag")
    }

    func closeEdit() {
        guard let tag = editingTag else { return }
        tag.newColor = tag.tag.color
        tag.isNameValid = true
        tag.canCommit = false
        endEditing()
    }

    func renameTextChanged(_ text: String) {
        guard let tag = editingTag else { return }
        tag.newName = text
        tag.isNameValid = text.isEmpty || (Self.isNameValid(text) && !tags.contains { $0.tag.name == text && tag.tag.name != text })
        tag.canCommit = !text.isEmpty && tag.isNameValid && (text != tag.tag.name || tag.newColor != tag.tag.color)
        propertyChanged.send("EditingTag")
    }

    func editColorChanged(_ color: String) {
        guard let tag = editingTag else { return }
        tag.newColor = color
        tag.canCommit = tag.isNameValid && (tag.newName != tag.tag.name || color != tag.tag.color)
        propertyChanged.send("EditingTag")
    }

    func commitChanges() {
        guard let tag = editingTag, tag.canCommit else { return }
        endEditing()
        var newTagName = (tag.newName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while newTagName.hasSuffix(".") { newTagName.removeLast() }
        if newTagName != tag.tag.name || tag.newColor != tag.tag.color {
            editExistingTag(tag, newTagName, tag.newColor)
        }
    }

    func newTagNameChanged(_ text: String) {
        newTag.name = text
        newTag.isNameValid = text.isEmpty || (Self.isNameValid(text) && !tags.contains { text == $0.tag.name })
        propertyChanged.send("NewTag")
    }

    private func endEditing() {
        editingTag?.isEditing = false
        editingTag = nil
        propertyChanged.send("EditingTag")
    }

    static func isNameValid(_ name: String) -> Bool {
        !(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.hasPrefix(".") || name.hasSuffix("."))
    }
}

@MainActor
final class NewTagViewModel {
    var name = ""
    var color = "#FFFFFFFF"
    var isNameValid = true
    var canCommit: Bool { !name.isEmpty && isNameValid }

    // macOS: ColorHelpers.RandomColor -> a random Finder label colour, since Finder can only show those.
    func reset() {
        name = ""
        isNameValid = true
        color = String(format: "#FF%06X", FileTagsHelper.finderLabelColors.randomElement() ?? 0x9EA3A1)
    }
}
