// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@main
enum Program {
    @MainActor
    static func main() {
        // macOS: WinUI's STA entry point and Application.Start -> the AppKit main-thread run loop.
        let application = NSApplication.shared
        let delegate = App()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) {
            application.run()
        }
    }
}
