// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct KeyModifiers: OptionSet, Hashable {
    let rawValue: UInt16

    static let none: Self = []
    static let ctrl = Self(rawValue: 1 << 0)
    static let alt = Self(rawValue: 1 << 1)
    static let shift = Self(rawValue: 1 << 2)
    static let win = Self(rawValue: 1 << 3)
    static let control = Self(rawValue: 1 << 4)

    static let ctrlAlt: Self = [.ctrl, .alt]
    static let ctrlShift: Self = [.ctrl, .shift]
    static let ctrlWin: Self = [.ctrl, .win]
    static let altShift: Self = [.alt, .shift]
    static let altWin: Self = [.alt, .win]
    static let shiftWin: Self = [.shift, .win]
    static let ctrlAltShift: Self = [.ctrl, .alt, .shift]
    static let ctrlAltWin: Self = [.ctrl, .alt, .win]
    static let ctrlShiftWin: Self = [.ctrl, .shift, .win]
    static let altShiftWin: Self = [.alt, .shift, .win]
    static let altCtrlShiftWin: Self = [.alt, .ctrl, .shift, .win]

    // macOS: upstream Ctrl and Alt -> Command and Option; Windows-key chords have no equivalent.
    var modifierMask: NSEvent.ModifierFlags {
        var mask: NSEvent.ModifierFlags = []
        if contains(.ctrl) { mask.insert(.command) }
        if contains(.alt) { mask.insert(.option) }
        if contains(.shift) { mask.insert(.shift) }
        if contains(.control) { mask.insert(.control) }
        return mask
    }

    init(rawValue: UInt16) { self.rawValue = rawValue }

    init(_ mask: NSEvent.ModifierFlags) {
        self = []
        if mask.contains(.command) { insert(.ctrl) }
        if mask.contains(.option) { insert(.alt) }
        if mask.contains(.shift) { insert(.shift) }
        if mask.contains(.control) { insert(.control) }
    }
}
