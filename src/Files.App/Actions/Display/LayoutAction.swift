// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class ToggleLayoutAction: IToggleAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var hotKey: HotKey { .none }
    var category: ActionCategory { .layout }
    var layout: LayoutTypes { .none }
    var isExecutable: Bool { content.shellPage != nil }
    var isOn: Bool { display.displayedLayoutType == layout }

    func executeAsync(_ parameter: Any?) async throws {
        display.layoutType = layout
        display.updateOpenTabsPreferences()
    }
}

final class LayoutDetailsAction: ToggleLayoutAction {
    override var label: String { "Details".getLocalizedResource() }

    override var description: String { "LayoutDetailsDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.Details") }

    override var hotKey: HotKey { HotKey(.number1, .ctrlShift) }

    override var layout: LayoutTypes { .details }
}

final class LayoutListAction: ToggleLayoutAction {
    override var label: String { "List".getLocalizedResource() }

    override var description: String { "LayoutListDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.List") }

    override var hotKey: HotKey { HotKey(.number2, .ctrlShift) }

    override var layout: LayoutTypes { .list }
}

final class LayoutCardsAction: ToggleLayoutAction {
    override var label: String { "Cards".getLocalizedResource() }

    override var description: String { "LayoutCardsDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.Cards") }

    // macOS: Cmd+Shift+3, 4, 5 and 6 are system screenshot keys and Cmd+1 to 9 select tabs, so Option is added for 3 to 6.
    override var hotKey: HotKey { HotKey(.number3, .ctrlAltShift) }

    override var layout: LayoutTypes { .cards }
}

final class LayoutGridAction: ToggleLayoutAction {
    override var label: String { "Grid".getLocalizedResource() }

    override var description: String { "LayoutGridDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.Grid") }

    override var hotKey: HotKey { HotKey(.number4, .ctrlAltShift) }

    override var layout: LayoutTypes { .grid }
}

final class LayoutColumnsAction: ToggleLayoutAction {
    override var label: String { "Columns".getLocalizedResource() }

    override var description: String { "LayoutColumnsDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.Columns") }

    override var hotKey: HotKey { HotKey(.number5, .ctrlAltShift) }

    override var isExecutable: Bool {
        super.isExecutable && content.pageType != .recycleBin
    }

    override var layout: LayoutTypes { .columns }
}

final class LayoutAdaptiveAction: ToggleLayoutAction {
    override var label: String { "Adaptive".getLocalizedResource() }

    override var description: String { "LayoutAdaptiveDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.Auto") }

    override var hotKey: HotKey { HotKey(.number6, .ctrlAltShift) }

    override var isExecutable: Bool {
        super.isExecutable && display.isLayoutAdaptiveEnabled
    }

    override var layout: LayoutTypes { .adaptive }
    override var isOn: Bool { display.layoutType == .adaptive }

    override func executeAsync(_ parameter: Any?) async throws {
        display.layoutType = isOn ? display.displayedLayoutType : .adaptive
    }
}

struct LayoutIncreaseSizeAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var layout: any ILayoutSettingsService { ioc.getRequiredService(ILayoutSettingsService.self) }

    var label: String { "IncreaseSize".getLocalizedResource() }

    var description: String { "LayoutIncreaseSizeDescription".getLocalizedResource() }

    var category: ActionCategory { .layout }

    var hotKey: HotKey { HotKey(.add, .ctrl) }

    var mediaHotKey: HotKey { HotKey(.oemPlus, .ctrl, isVisible: false) }

    var isExecutable: Bool {
        content.pageType != .home && display.displayedLayoutType != .none
    }

    func executeAsync(_ parameter: Any?) async throws {
        LayoutCycler.cycle(display, settings: layout, skipColumns: [.recycleBin, .searchResults].contains(content.pageType), forward: true)
    }
}

struct LayoutDecreaseSizeAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var display: any IDisplayPageContext { ioc.getRequiredService(IDisplayPageContext.self) }

    private var layout: any ILayoutSettingsService { ioc.getRequiredService(ILayoutSettingsService.self) }

    var label: String { "DecreaseSize".getLocalizedResource() }

    var description: String { "LayoutDecreaseSizeDescription".getLocalizedResource() }

    var category: ActionCategory { .layout }

    var hotKey: HotKey { HotKey(.subtract, .ctrl) }

    var mediaHotKey: HotKey { HotKey(.oemMinus, .ctrl, isVisible: false) }

    var isExecutable: Bool {
        content.pageType != .home && display.displayedLayoutType != .none
    }

    func executeAsync(_ parameter: Any?) async throws {
        LayoutCycler.cycle(display, settings: layout, skipColumns: [.recycleBin, .searchResults].contains(content.pageType), forward: false)
    }
}

@MainActor
enum LayoutCycler {
    private static let order: [LayoutTypes] = [.details, .list, .cards, .grid, .columns]

    static func cycle(_ display: any IDisplayPageContext, settings: any ILayoutSettingsService, skipColumns: Bool, forward: Bool) {
        let current = display.displayedLayoutType
        let available = skipColumns ? order.filter { $0 != .columns } : order
        guard let index = available.firstIndex(of: current) else { return }
        let step = forward ? 1 : -1
        switch current {
        case .details:
            if let size = DetailsViewSizeKind(rawValue: settings.detailsViewSize.rawValue + step) {
                settings.detailsViewSize = size
                return
            }
        case .list:
            if let size = ListViewSizeKind(rawValue: settings.listViewSize.rawValue + step) {
                settings.listViewSize = size
                return
            }
        case .cards:
            if let size = CardsViewSizeKind(rawValue: settings.cardsViewSize.rawValue + step) {
                settings.cardsViewSize = size
                return
            }
        case .grid:
            if let size = GridViewSizeKind(rawValue: settings.gridViewSize.rawValue + step) {
                settings.gridViewSize = size
                return
            }
        case .columns:
            if let size = ColumnsViewSizeKind(rawValue: settings.columnsViewSize.rawValue + step) {
                settings.columnsViewSize = size
                return
            }
        case .none, .adaptive:
            return
        }

        let next = available[(index + step + available.count) % available.count]
        switch next {
        case .details: settings.detailsViewSize = forward ? .compact : .extraLarge
        case .list: settings.listViewSize = forward ? .compact : .extraLarge
        case .cards: settings.cardsViewSize = forward ? .small : .extraLarge
        case .grid: settings.gridViewSize = forward ? .small : .extraLarge
        case .columns: settings.columnsViewSize = forward ? .compact : .extraLarge
        case .none, .adaptive: return
        }
        display.layoutType = next
        display.updateOpenTabsPreferences()
    }
}
