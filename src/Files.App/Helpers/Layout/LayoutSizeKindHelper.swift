// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

enum LayoutSizeKindHelper {
    static func getDetailsViewRowHeight(_ size: DetailsViewSizeKind) -> CGFloat {
        [28, 36, 40, 44, 48][size.rawValue - 1]
    }

    static func getListViewRowHeight(_ size: ListViewSizeKind) -> CGFloat {
        [24, 32, 36, 40, 44][size.rawValue - 1]
    }

    static func getColumnsViewRowHeight(_ size: ColumnsViewSizeKind) -> CGFloat {
        [24, 32, 36, 40, 44][size.rawValue - 1]
    }

    static func getGridViewItemWidth(_ size: GridViewSizeKind) -> CGFloat {
        CGFloat(60 + 20 * size.rawValue)
    }

    @MainActor
    static func getIconSize(_ layout: LayoutTypes, settings: any ILayoutSettingsService) -> CGFloat {
        let rowSizes: [CGFloat] = [16, 16, 20, 24, 32]
        switch layout {
        case .list: return rowSizes[settings.listViewSize.rawValue - 1]
        case .columns: return rowSizes[settings.columnsViewSize.rawValue - 1]
        case .cards: return [64, 64, 80, 96][settings.cardsViewSize.rawValue - 1]
        case .grid:
            if settings.gridViewSize == .small { return 96 }
            return settings.gridViewSize.rawValue <= GridViewSizeKind.large.rawValue ? 128 : 256
        default: return rowSizes[settings.detailsViewSize.rawValue - 1]
        }
    }
}
