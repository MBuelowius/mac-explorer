// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

enum Keys: String, CaseIterable, Codable {
    case none = "None"
    case enter = "Enter"
    case space = "Space"
    case escape = "Escape"
    case back = "Back"
    case tab = "Tab"
    case insert = "Insert"
    case delete = "Delete"
    case left = "Left"
    case right = "Right"
    case down = "Down"
    case up = "Up"
    case home = "Home"
    case end = "End"
    case pageDown = "PageDown"
    case pageUp = "PageUp"
    case separator = "Separator"
    case pause = "Pause"
    case sleep = "Sleep"
    case clear = "Clear"
    case print = "Print"
    case help = "Help"
    case mouse4 = "Mouse4"
    case mouse5 = "Mouse5"
    case f1 = "F1"
    case f2 = "F2"
    case f3 = "F3"
    case f4 = "F4"
    case f5 = "F5"
    case f6 = "F6"
    case f7 = "F7"
    case f8 = "F8"
    case f9 = "F9"
    case f10 = "F10"
    case f11 = "F11"
    case f12 = "F12"
    case f13 = "F13"
    case f14 = "F14"
    case f15 = "F15"
    case f16 = "F16"
    case f17 = "F17"
    case f18 = "F18"
    case f19 = "F19"
    case f20 = "F20"
    case f21 = "F21"
    case f22 = "F22"
    case f23 = "F23"
    case f24 = "F24"
    case number0 = "Number0"
    case number1 = "Number1"
    case number2 = "Number2"
    case number3 = "Number3"
    case number4 = "Number4"
    case number5 = "Number5"
    case number6 = "Number6"
    case number7 = "Number7"
    case number8 = "Number8"
    case number9 = "Number9"
    case pad0 = "Pad0"
    case pad1 = "Pad1"
    case pad2 = "Pad2"
    case pad3 = "Pad3"
    case pad4 = "Pad4"
    case pad5 = "Pad5"
    case pad6 = "Pad6"
    case pad7 = "Pad7"
    case pad8 = "Pad8"
    case pad9 = "Pad9"
    case a = "A"
    case b = "B"
    case c = "C"
    case d = "D"
    case e = "E"
    case f = "F"
    case g = "G"
    case h = "H"
    case i = "I"
    case j = "J"
    case k = "K"
    case l = "L"
    case m = "M"
    case n = "N"
    case o = "O"
    case p = "P"
    case q = "Q"
    case r = "R"
    case s = "S"
    case t = "T"
    case u = "U"
    case v = "V"
    case w = "W"
    case x = "X"
    case y = "Y"
    case z = "Z"
    case add = "Add"
    case subtract = "Subtract"
    case multiply = "Multiply"
    case divide = "Divide"
    case decimal = "Decimal"
    case oem1 = "Oem1"
    case oem2 = "Oem2"
    case oem3 = "Oem3"
    case oem4 = "Oem4"
    case oem5 = "Oem5"
    case oem6 = "Oem6"
    case oem7 = "Oem7"
    case oem8 = "Oem8"
    case oemPlus = "OemPlus"
    case oemComma = "OemComma"
    case oemMinus = "OemMinus"
    case oemPeriod = "OemPeriod"
    case oem102 = "Oem102"
    case oemClear = "OemClear"
    case application = "Application"
    case application1 = "Application1"
    case application2 = "Application2"
    case mail = "Mail"
    case goHome = "GoHome"
    case goBack = "GoBack"
    case goForward = "GoForward"
    case refresh = "Refresh"
    case browserStop = "BrowserStop"
    case search = "Search"
    case favorites = "Favorites"
    case playPause = "PlayPause"
    case mediaStop = "MediaStop"
    case previousTrack = "PreviousTrack"
    case nextTrack = "NextTrack"
    case mediaSelect = "MediaSelect"
    case mute = "Mute"
    case volumeDown = "VolumeDown"
    case volumeUp = "VolumeUp"
    case atSign = "AtSign"

    // macOS: Win32 virtual key translation -> AppKit key equivalent characters.
    var keyEquivalent: String? {
        switch self {
        case .a, .b, .c, .d, .e, .f, .g, .h, .i, .j, .k, .l, .m,
             .n, .o, .p, .q, .r, .s, .t, .u, .v, .w, .x, .y, .z:
            rawValue.lowercased()
        case .number0, .number1, .number2, .number3, .number4, .number5, .number6, .number7, .number8, .number9,
             .pad0, .pad1, .pad2, .pad3, .pad4, .pad5, .pad6, .pad7, .pad8, .pad9:
            String(rawValue.suffix(1))
        case .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12,
             .f13, .f14, .f15, .f16, .f17, .f18, .f19, .f20, .f21, .f22, .f23, .f24:
            functionKey(NSF1FunctionKey + Int(rawValue.dropFirst())! - 1)
        case .atSign: "@"
        case .enter: "\r"
        case .space: " "
        case .escape: "\u{1B}"
        case .back: "\u{08}"
        case .tab: "\t"
        case .insert: functionKey(NSInsertFunctionKey)
        case .delete: "\u{7F}"
        case .left: functionKey(NSLeftArrowFunctionKey)
        case .right: functionKey(NSRightArrowFunctionKey)
        case .down: functionKey(NSDownArrowFunctionKey)
        case .up: functionKey(NSUpArrowFunctionKey)
        case .home: functionKey(NSHomeFunctionKey)
        case .end: functionKey(NSEndFunctionKey)
        case .pageDown: functionKey(NSPageDownFunctionKey)
        case .pageUp: functionKey(NSPageUpFunctionKey)
        case .clear, .oemClear: functionKey(NSClearDisplayFunctionKey)
        case .help: functionKey(NSHelpFunctionKey)
        case .pause: functionKey(NSPauseFunctionKey)
        case .print: functionKey(NSPrintFunctionKey)
        case .add: "+"
        case .subtract, .oemMinus: "-"
        case .multiply: "*"
        case .divide, .oem2: "/"
        case .decimal, .oemPeriod: "."
        case .oem1: ";"
        case .oem3: "`"
        case .oem4: "["
        case .oem5: "\\"
        case .oem6: "]"
        case .oem7: "'"
        case .oemPlus: "="
        case .oemComma, .separator: ","
        case .none, .sleep, .mouse4, .mouse5, .oem8, .oem102, .application, .application1, .application2,
             .mail, .goHome, .goBack, .goForward, .refresh, .browserStop, .search, .favorites, .playPause,
             .mediaStop, .previousTrack, .nextTrack, .mediaSelect, .mute, .volumeDown, .volumeUp:
            nil
        }
    }

    var isNumericPad: Bool {
        switch self {
        case .pad0, .pad1, .pad2, .pad3, .pad4, .pad5, .pad6, .pad7, .pad8, .pad9,
             .add, .subtract, .multiply, .divide, .decimal, .separator:
            true
        default:
            false
        }
    }

    var localizedLabel: String {
        switch self {
        case .none: ""
        case .enter: "Return"
        case .back: "Delete"
        case .delete: "Forward Delete"
        case .left: "←"
        case .right: "→"
        case .up: "↑"
        case .down: "↓"
        case .space, .escape, .tab, .home, .end, .pageUp, .pageDown, .clear, .pause, .print, .help, .insert:
            rawValue
        default:
            if isNumericPad, let keyEquivalent {
                "NumPad " + keyEquivalent
            } else if rawValue.hasPrefix("F"), rawValue.dropFirst().first?.isNumber == true {
                rawValue
            } else {
                keyEquivalent?.uppercased() ?? rawValue
            }
        }
    }

    private func functionKey(_ value: Int) -> String {
        String(UnicodeScalar(value)!)
    }
}
