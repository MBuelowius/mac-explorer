import AppKit
import Foundation
import Testing

@MainActor
struct WindowAppearanceSnapshot {
    weak var window: NSWindow?
    let appearance: NSAppearance?
}

// Synchronous and asynchronous fixtures share the process delegate and standard preferences.
@Suite(.serialized) @MainActor
struct AppKitWindowTests {
    static func temporaryRoot(_ name: String) throws -> URL {
        // These raw-identity assertions need one path spelling for enumeration and navigation.
        let cache = try #require(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let root = cache.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
