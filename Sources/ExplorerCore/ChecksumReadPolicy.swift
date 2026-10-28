import Foundation

public enum ChecksumReadError: LocalizedError, Equatable {
    case downloadConsentRequired(URL)
    case downloadDeclined

    public var errorDescription: String? {
        switch self {
        case .downloadConsentRequired(let url):
            return "Download consent is required before calculating the checksum of \(url.lastPathComponent)."
        case .downloadDeclined:
            return "Download declined. No checksums were calculated."
        }
    }
}

// Metadata checks never open file contents. Keep the existing iCloud signal conservative:
// a ubiquitous item without a current local version needs an explicit download choice.
struct ChecksumReadPolicy: Sendable {
    enum Availability: Sendable, Equatable { case local, downloadRequired }

    let availability: @Sendable (URL) throws -> Availability
    let startDownload: @Sendable (URL) throws -> Void
    let waitForStatusChange: @Sendable () async throws -> Void
    var checkDownloadError: @Sendable (URL) throws -> Void = { _ in }

    static func availability(for url: URL) throws -> Availability {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return availability(isUbiquitous: values.isUbiquitousItem, status: values.ubiquitousItemDownloadingStatus)
    }

    static func availability(isUbiquitous: Bool?, status: URLUbiquitousItemDownloadingStatus?) -> Availability {
        isUbiquitous == true && status != .current ? .downloadRequired : .local
    }

    static let native = ChecksumReadPolicy(
        availability: { try availability(for: $0) },
        startDownload: { try FileManager.default.startDownloadingUbiquitousItem(at: $0) },
        waitForStatusChange: { try await Task.sleep(for: .milliseconds(250)) },
        checkDownloadError: { url in
            var fresh = url
            fresh.removeAllCachedResourceValues()
            let values = try fresh.resourceValues(forKeys: [.ubiquitousItemDownloadingErrorKey])
            if let error = values.ubiquitousItemDownloadingError { throw error }
        }
    )
}
