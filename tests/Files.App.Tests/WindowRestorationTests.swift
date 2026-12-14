// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Testing
@testable import FilesApp

@Test @MainActor func windowRestorableStateRoundTrip() throws {
    let tabs = [
        TabBarItemParameter(leftPane: "/tmp/a", rightPane: "/tmp/b", arrangement: .vertical, activePane: 1),
        TabBarItemParameter(leftPane: "Home", rightPane: nil, arrangement: .horizontal, activePane: 0)
    ].compactMap { $0.serialize() }
    let state = MainPageViewModel.RestorableState(tabs: tabs, selectedIndex: 1)

    let archiver = NSKeyedArchiver(requiringSecureCoding: true)
    state.encode(with: archiver)
    let unarchiver = try NSKeyedUnarchiver(forReadingFrom: archiver.encodedData)
    let decoded = try #require(MainPageViewModel.RestorableState(coder: unarchiver))

    #expect(decoded == state)
    let split = try #require(TabBarItemParameter.deserialize(decoded.tabs[0]))
    #expect(split.rightPane == "/tmp/b" && split.arrangement == .vertical && split.activePane == 1)

    // A window encoded without tabs is not restored.
    let empty = try NSKeyedUnarchiver(forReadingFrom: NSKeyedArchiver(requiringSecureCoding: true).encodedData)
    #expect(MainPageViewModel.RestorableState(coder: empty) == nil)
}
