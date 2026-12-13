// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
indirect enum ContextMenuFlyoutItemViewModel {
    case command(any IRichCommand)
    case submenu(String, [Self])
    case separator
}
