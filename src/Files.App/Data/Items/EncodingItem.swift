// Copyright (c) 2024 Files Community
// Licensed under the MIT License. See the LICENSE.

import Foundation

struct EncodingItem {
    // macOS: System.Text.Encoding -> its IANA charset name, which bsdtar's hdrcharset option (iconv) and
    // CFStringConvertIANACharSetNameToEncoding both accept.
    let code: String?
    let name: String

    init(_ code: String?) {
        self.code = code
        guard let code else {
            name = "Default".getLocalizedResource()
            return
        }
        name = String.localizedName(of: Self.stringEncoding(code))
    }

    init(code: String, name: String) {
        self.code = code
        self.name = name
    }

    static func stringEncoding(_ code: String) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringConvertIANACharSetNameToEncoding(code as CFString)))
    }

    static let defaults: [EncodingItem] = [
        nil, // System Default
        "UTF-8",
        // All possible Windows system encodings
        // reference: https://en.wikipedia.org/wiki/Windows_code_page
        // East Asian
        "shift_jis", // Japanese
        "gb18030", // Simplified Chinese
        "big5", // Traditional Chinese
        "ks_c_5601-1987", // Korean
        // Southeast Asian
        "Windows-1258", // Vietnamese
        "Windows-874", // Thai
        // Middle East
        "Windows-1256", // Arabic
        "Windows-1255", // Hebrew
        "Windows-1254", // Turkish
        // European
        "Windows-1252", // Western European
        "Windows-1250", // Central European
        "Windows-1251", // Cyrillic
        "Windows-1253", // Greek
        "Windows-1257", // Baltic
        "macintosh"
    ].map(EncodingItem.init)
}
