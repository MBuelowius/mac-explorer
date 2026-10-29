import AppKit
import ExplorerCore

@MainActor
func fileGroupingMenu(target: ExplorerWindow?) -> NSMenu {
    let menu = NSMenu(title: "Group By")
    for (index, grouping) in FileGrouping.allCases.enumerated() {
        let item = menu.addItem(withTitle: grouping.title, action: #selector(ExplorerWindow.changeIconGrouping(_:)), keyEquivalent: "")
        item.representedObject = grouping.rawValue
        item.tag = index
        item.target = target
        if grouping.isDate {
            let units = NSMenu(title: grouping.title)
            for unit in FileGroupDateUnit.allCases {
                let choice = units.addItem(withTitle: unit.title, action: #selector(ExplorerWindow.changeDateGrouping(_:)), keyEquivalent: "")
                choice.representedObject = ["group": grouping.rawValue, "unit": unit.rawValue]
                choice.target = target
            }
            item.submenu = units
        }
    }
    menu.addItem(.separator())
    for (title, direction) in [("Group Ascending", FileGroupDirection.ascending), ("Group Descending", .descending)] {
        let item = menu.addItem(withTitle: title, action: #selector(ExplorerWindow.changeGroupDirection(_:)), keyEquivalent: "")
        item.representedObject = direction.rawValue
        item.target = target
    }
    return menu
}
