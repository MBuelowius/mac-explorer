import Foundation
import Testing

// Async navigation fixtures retain NSApplication.delegate and standard preferences across await.
@Suite(.serialized) @MainActor
struct NavigationWindowTests {
    static func temporaryRoot(_ name: String) throws -> URL {
        // These raw-identity assertions need one path spelling for enumeration and navigation.
        let cache = try #require(FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first)
        let root = cache.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }
}
