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
    }

    let blogPostUrl = URL(string: "https://github.com/MBuelowius/refiles/releases")!
    private let apiUrl = URL(string: "https://api.github.com/repos/MBuelowius/refiles/releases?per_page=10")!

    func loadReleasesAsync() async throws -> [Release] {
        var request = URLRequest(url: apiUrl)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([Release].self, from: data)
    }
}
