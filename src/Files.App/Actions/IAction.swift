// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IAction {
    var label: String { get }
    var description: String { get }
    var extendedLabel: String { get }
    var glyph: RichGlyph { get }
    var accessKey: String { get }
    var hotKey: HotKey { get }
    var secondHotKey: HotKey { get }
    var thirdHotKey: HotKey { get }
    var mediaHotKey: HotKey { get }
    var automationId: String { get }
    var isExecutable: Bool { get }
    var isServiceAvailable: Bool { get }
    var isAccessibleGlobally: Bool { get }
    var category: ActionCategory { get }
    func executeAsync(_ parameter: Any?) async throws
}

extension IAction {
    var extendedLabel: String { label }
    var glyph: RichGlyph { .none }
    var accessKey: String { "" }
    var hotKey: HotKey { .none }
    var secondHotKey: HotKey { .none }
    var thirdHotKey: HotKey { .none }
    var mediaHotKey: HotKey { .none }
    var automationId: String { "" }
    var isExecutable: Bool { true }
    var isServiceAvailable: Bool { true }
    var isAccessibleGlobally: Bool { true }
    var category: ActionCategory { .unspecified }
}
