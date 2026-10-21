import AppKit

@MainActor
final class LocationMenuItem: NSMenuItem {
    private let perform: () -> Void
    init(_ title: String, perform: @escaping () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { perform() }
}

@MainActor
struct LocationSections {
    let key: String
    let titles: [String]
    var order: [String] {
        let saved = UserDefaults.standard.stringArray(forKey: key + ".order") ?? []
        return saved.filter { titles.contains($0) } + titles.filter { !saved.contains($0) }
    }
    func visible(_ title: String) -> Bool {
        !(UserDefaults.standard.stringArray(forKey: key + ".hidden") ?? []).contains(title)
    }
    func menu(changed: @escaping () -> Void) -> NSMenu {
        let menu = NSMenu()
        for title in order {
            let item = LocationMenuItem(title) {
                var hidden = UserDefaults.standard.stringArray(forKey: key + ".hidden") ?? []
                if hidden.contains(title) { hidden.removeAll { $0 == title } } else { hidden.append(title) }
                UserDefaults.standard.set(hidden, forKey: key + ".hidden")
                changed()
            }
            item.state = visible(title) ? .on : .off
            menu.addItem(item)
        }
        menu.addItem(.separator())
        for (index, title) in order.enumerated() {
            let item = NSMenuItem(title: "Move \(title)", action: nil, keyEquivalent: "")
            let moves = NSMenu()
            for (label, offset) in [("Up", -1), ("Down", 1)] {
                let move = LocationMenuItem(label) {
                    var updated = order
                    updated.swapAt(index, index + offset)
                    UserDefaults.standard.set(updated, forKey: key + ".order")
                    changed()
                }
                move.isEnabled = order.indices.contains(index + offset)
                moves.addItem(move)
            }
            item.submenu = moves
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(LocationMenuItem("Restore Defaults") {
            UserDefaults.standard.removeObject(forKey: key + ".hidden")
            UserDefaults.standard.removeObject(forKey: key + ".order")
            changed()
        })
        return menu
    }
}
