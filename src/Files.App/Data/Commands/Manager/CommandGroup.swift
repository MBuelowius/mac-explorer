// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct CommandGroup {
    let name: String
    let displayName: String
    let description: String
    let glyph: RichGlyph
    let accessKey: String
    let category: ActionCategory
    let commands: [CommandCodes]
    var automationId = ""
}
