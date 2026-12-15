// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

enum LayoutSizeKindHelper {
    // macOS: upstream's 24–48 pt WinUI rows -> AppKit's 24 pt table row for the default Small size, with Compact at
    // Finder's 20 pt list row. A small or large row size style (Appearance > Sidebar icon size, as AppKit reports
    // it) moves the whole scale one step.
    private static let rowHeights: [CGFloat] = [18, 20, 24, 28, 32, 40, 48]

    static func rowHeight(_ size: Int, style: NSTableView.RowSizeStyle) -> CGFloat {
        let step = style == .small ? -1 : style == .large ? 1 : 0
        return rowHeights[size + step]
    }

    // macOS: upstream grows the tile while the icon jumps between 96, 128 and 256 pt; here the icon grows 16 pt per
    // step (128 pt at the default Large, as upstream) and the tile keeps Finder's icon view spacing around it.
    static func getGridViewIconSize(_ size: GridViewSizeKind) -> CGFloat {
        CGFloat(16 * size.rawValue)
    }

    @MainActor
    static func getIconSize(_ layout: LayoutTypes, settings: any ILayoutSettingsService) -> CGFloat {
        let rowSizes: [CGFloat] = [16, 16, 20, 24, 32]
        switch layout {
        case .list: return rowSizes[settings.listViewSize.rawValue - 1]
        case .columns: return rowSizes[settings.columnsViewSize.rawValue - 1]
        case .cards: return [64, 64, 80, 96][settings.cardsViewSize.rawValue - 1]
        case .grid: return getGridViewIconSize(settings.gridViewSize)
        default: return rowSizes[settings.detailsViewSize.rawValue - 1]
        }
    }
}
