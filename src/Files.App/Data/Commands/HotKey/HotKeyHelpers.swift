// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

enum HotKeyHelpers {
    // macOS: WinUI InputKeyboardSource -> the current AppKit modifier flags.
    static func getCurrentKeyModifiers() -> KeyModifiers {
        KeyModifiers(NSEvent.modifierFlags)
    }

    // macOS: WinUI virtual-key input -> AppKit key and auxiliary mouse events.
    static func hotKey(for event: NSEvent) -> HotKey? {
        let modifiers = KeyModifiers(event.modifierFlags)
        switch event.type {
        case .otherMouseDown:
            switch event.buttonNumber {
            case 3: return HotKey(.mouse4, modifiers)
            case 4: return HotKey(.mouse5, modifiers)
            default: return nil
            }
        case .keyDown:
            if event.characters == "@", modifiers.isDisjoint(with: [.ctrl, .control]) {
                return HotKey(.atSign)
            }
            guard let characters = event.characters(byApplyingModifiers: []), !characters.isEmpty else { return nil }
            switch characters {
            case "\u{7F}": return HotKey(.back, modifiers)
            case String(UnicodeScalar(NSDeleteFunctionKey)!): return HotKey(.delete, modifiers)
            case "\u{19}": return HotKey(.tab, modifiers)
            default: break
            }

            let key = characters.lowercased()
            if event.modifierFlags.contains(.numericPad),
               let numericKey = Keys.allCases.first(where: { $0.isNumericPad && $0.keyEquivalent == key }) {
                return HotKey(numericKey, modifiers)
            }
            guard let ordinaryKey = Keys.allCases.first(where: { !$0.isNumericPad && $0.keyEquivalent == key }) else {
                return nil
            }
            return HotKey(ordinaryKey, modifiers)
        default:
            return nil
        }
    }
}
