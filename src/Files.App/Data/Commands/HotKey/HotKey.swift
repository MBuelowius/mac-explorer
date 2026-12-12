// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct HotKey: Hashable, CustomStringConvertible {
    static let none = HotKey(.none)

    var key: Keys
    var modifier: KeyModifiers
    var isVisible: Bool

    init(_ key: Keys, _ modifier: KeyModifiers = .none, isVisible: Bool = true) {
        self.key = key
        self.modifier = modifier
        self.isVisible = isVisible
    }

    var isNone: Bool { key == .none && modifier.isEmpty }

    var rawLabel: String {
        var parts = [(KeyModifiers.alt, "Alt"), (.ctrl, "Ctrl"), (.shift, "Shift"), (.win, "Win"), (.control, "Control")]
            .compactMap { modifier.contains($0.0) ? $0.1 : nil }
        if key != .none { parts.append(key.rawValue) }
        return parts.joined(separator: "+")
    }

    var localizedLabel: String {
        var parts = [(KeyModifiers.control, "Control"), (.alt, "Option"), (.shift, "Shift"), (.ctrl, "Cmd"), (.win, "Win")]
            .compactMap { modifier.contains($0.0) ? $0.1 : nil }
        if key != .none { parts.append(key.localizedLabel) }
        return parts.joined(separator: "+")
    }

    var description: String { localizedLabel }

    var menuKeyEquivalent: (key: String, modifierMask: NSEvent.ModifierFlags)? {
        guard !modifier.contains(.win), let keyEquivalent = key.keyEquivalent else { return nil }
        var modifiers = modifier.modifierMask
        if key.isNumericPad { modifiers.insert(.numericPad) }
        return (keyEquivalent, modifiers)
    }

    static func parse(_ code: String, localized: Bool = true) -> Self {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return .none }
        let hasPlusKey = code == "+" || code.hasSuffix("++")
        let prefix = hasPlusKey ? String(code.dropLast(code == "+" ? 1 : 2)) : code
        var parts = prefix.split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        if prefix.isEmpty { parts = [] }
        if hasPlusKey { parts.append("+") }
        var modifiers: KeyModifiers = []
        var key: Keys = .none
        for part in parts {
            switch part.lowercased() {
            case "ctrl", "cmd", "command": modifiers.insert(.ctrl)
            case "alt", "option", "menu": modifiers.insert(.alt)
            case "shift": modifiers.insert(.shift)
            case "win", "windows": modifiers.insert(.win)
            case "control": modifiers.insert(.control)
            default:
                if part == "+" {
                    guard key == .none else { return .none }
                    key = .oemPlus
                    modifiers.insert(.shift)
                    continue
                }
                let match = (localized ? Keys.allCases.first { $0.localizedLabel.caseInsensitiveCompare(part) == .orderedSame } : nil)
                    ?? Keys.allCases.first { $0.rawValue.caseInsensitiveCompare(part) == .orderedSame }
                    ?? Keys.allCases.first { !$0.isNumericPad && $0.keyEquivalent?.caseInsensitiveCompare(part) == .orderedSame }
                guard key == .none, let match, match != .none else { return .none }
                key = match
            }
        }
        return Self(key, modifiers)
    }

    func asCollection() -> HotKeyCollection { HotKeyCollection(self) }
}
