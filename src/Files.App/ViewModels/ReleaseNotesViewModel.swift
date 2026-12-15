// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

// macOS: the files.community blog post for the installed version -> the GitHub releases of MBuelowius/refiles,
// newest first. The sponsor link pointed at upstream's sponsor page and is not carried over.
@MainActor
final class ReleaseNotesViewModel {
    struct Release: Decodable {
        let name: String?
        let tagName: String
        let body: String?
        let draft: Bool
        let prerelease: Bool
    }

    let blogPostUrl = URL(string: "https://github.com/MBuelowius/refiles/releases")!
    private let apiUrl = URL(string: "https://api.github.com/repos/MBuelowius/refiles/releases?per_page=10")!

    func loadReleasesAsync() async throws -> [Release] {
        var request = URLRequest(url: apiUrl)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([Release].self, from: data)
    }

    // Release notes and update checks use the same published releases.
    static func latestUpdate(in releases: [Release], installedVersion: String) -> Release? {
        guard let installed = versionComponents(installedVersion) else { return nil }
        return releases.compactMap { release -> (release: Release, version: [Int])? in
            guard !release.draft, !release.prerelease, let version = versionComponents(release.tagName),
                  installed.lexicographicallyPrecedes(version) else { return nil }
            return (release, version)
        }.max { $0.version.lexicographicallyPrecedes($1.version) }?.release
    }

    private static func versionComponents(_ tag: String) -> [Int]? {
        let version = tag.hasPrefix("v") ? tag.dropFirst() : tag[...]
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let numbers = parts.compactMap { part -> Int? in
            guard !part.isEmpty, part.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
            return Int(part)
        }
        return numbers.count == parts.count ? numbers : nil
    }
}
