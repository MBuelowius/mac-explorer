// Copyright (c) Files Community
// Licensed under the MIT License.

final class DeleteItemPermanentlyAction: BaseDeleteAction {
    override var label: String { "DeletePermanently".getLocalizedResource() }

    override var description: String { "DeleteItemPermanentlyDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "D" }

    override var category: ActionCategory { .fileSystem }

    override var hotKey: HotKey { HotKey(.back, .ctrlAlt) }

    override var permanently: Bool { true }
}
