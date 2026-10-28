import AppKit
import Darwin
import Testing

@main
struct AppKitTestMain {
    @MainActor
    static func main() {
        setenv("MAC_EXPLORER_APPKIT_TEST_HOST", "1", 1)
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        Task { await Testing.__swiftPMEntryPoint() as Never }
        application.run()
    }
}
