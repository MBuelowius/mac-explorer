// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesFTP
import Foundation
import os

public enum FTPDirectory {
    public struct Entry: Sendable {
        public let address: FTPAddress
        public let isFolder: Bool
        public let size: Int64?
        public let modified: Date?
    }

    public enum Failure: Error {
        case authenticationRequired
        case unavailable
        case unreadableListing
        case listingTooLarge
        case connectionFailed
    }

    private final class Listing {
        let cancelled: OSAllocatedUnfairLock<Bool>
        var bytes = Data()
        var exceededLimit = false

        init(cancelled: OSAllocatedUnfairLock<Bool>) {
            self.cancelled = cancelled
        }
    }

    public static func entries(at address: FTPAddress, credentials: FTPAddress.Credentials?) async throws -> [Entry] {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try fetch(address, credentials: credentials, listing: Listing(cancelled: cancelled))
                    })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    private static func fetch(_ address: FTPAddress, credentials: FTPAddress.Credentials?, listing: Listing) throws -> [Entry] {
        let context = Unmanaged.passUnretained(listing).toOpaque()
        for machineListing in [true, false] {
            guard !listing.cancelled.withLock({ $0 }) else { throw CancellationError() }
            let result = ftp_list(address.transferURL, credentials?.user ?? "anonymous", credentials?.password ?? "anonymous",
                                  address.requiresTLS, machineListing, { bytes, count, context in
                let listing = Unmanaged<Listing>.fromOpaque(context!).takeUnretainedValue()
                guard count > 0 else { return 0 }
                guard count <= 8 * 1024 * 1024 - listing.bytes.count else {
                    listing.exceededLimit = true
                    return 0
                }
                listing.bytes.append(UnsafeRawPointer(bytes!).assumingMemoryBound(to: UInt8.self), count: count)
                return count
            }, { context in
                Unmanaged<Listing>.fromOpaque(context!).takeUnretainedValue().cancelled.withLock { $0 ? 1 : 0 }
            }, context)
            guard !listing.cancelled.withLock({ $0 }) else { throw CancellationError() }
            if listing.exceededLimit { throw Failure.listingTooLarge }
            switch result {
            case FtpSuccess:
                return try parseListing(listing.bytes, at: address, machineListing: machineListing)
            case FtpListingUnsupported:
                listing.bytes.removeAll()
            case FtpAuthenticationRequired:
                throw Failure.authenticationRequired
            case FtpPathUnavailable:
                throw Failure.unavailable
            default:
                throw Failure.connectionFailed
            }
        }
        throw Failure.unreadableListing
    }

    static func parseListing(_ data: Data, at address: FTPAddress, machineListing: Bool) throws -> [Entry] {
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.timeZone = TimeZone(secondsFromGMT: 0)
        date.dateFormat = "yyyyMMddHHmmss"
        var recognizedLine = false
        var sawContent = false
        var entries: [Entry] = []
        var start = data.startIndex
        while start < data.endIndex {
            let end = data[start...].firstIndex(of: 10) ?? data.endIndex
            let bytes = data[start..<end]
            start = end == data.endIndex ? end : data.index(after: end)
            let content = bytes.last == 13 ? bytes.dropLast() : bytes[...]
            guard !content.isEmpty else { continue }
            sawContent = true
            guard let text = String(bytes: content, encoding: .utf8) else { throw Failure.unreadableListing }
            let line = text[...]
            let name: Substring
            let type: String
            let size: Int64?
            let modified: Date?
            if machineListing {
                guard let separator = line.firstIndex(of: " ") else { continue }
                let facts = line[..<separator].split(separator: ";").reduce(into: [String: Substring]()) { facts, field in
                    guard let equals = field.firstIndex(of: "=") else { return }
                    facts[field[..<equals].lowercased()] = field[field.index(after: equals)...]
                }
                guard let entryType = facts["type"]?.lowercased() else { continue }
                type = entryType
                name = line[line.index(after: separator)...]
                size = facts["size"].flatMap { Int64($0) }
                modified = facts["modify"].flatMap { date.date(from: String($0.prefix(14))) }
            } else {
                if line.hasPrefix("total ") { recognizedLine = true; continue }
                let fields = line.split(maxSplits: 8, whereSeparator: \.isWhitespace)
                if fields.count == 9, let mode = fields[0].first, fields[0].count >= 10, "-dlbcps".contains(mode) {
                    type = mode == "d" ? "dir" : mode == "-" ? "file" : "other"
                    name = fields[8].drop(while: \.isWhitespace)
                    size = Int64(fields[4])
                } else {
                    let fields = line.split(maxSplits: 3, whereSeparator: \.isWhitespace)
                    guard fields.count == 4, fields[0].contains("-"),
                          fields[1].contains(":"), fields[2].uppercased() == "<DIR>" || Int64(fields[2]) != nil else { continue }
                    type = fields[2].uppercased() == "<DIR>" ? "dir" : "file"
                    name = fields[3].drop(while: \.isWhitespace)
                    size = Int64(fields[2])
                }
                modified = nil
            }
            recognizedLine = true
            guard type == "dir" || type == "file", let child = address.child(named: String(name)) else { continue }
            guard entries.count < 50_000 else { throw Failure.listingTooLarge }
            entries.append(Entry(address: child, isFolder: type == "dir", size: size.flatMap { $0 >= 0 ? $0 : nil }, modified: modified))
        }
        guard recognizedLine || !sawContent else { throw Failure.unreadableListing }
        return entries
    }
}
