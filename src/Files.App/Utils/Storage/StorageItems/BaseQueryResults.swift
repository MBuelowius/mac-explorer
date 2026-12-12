// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: WinRT storage query options -> filename filters over the folder's async enumeration.
struct QueryOptions: Sendable {
    var applicationSearchFilter = ""
    var userSearchFilter = ""

    func filter(_ items: [any IStorageItem], startIndex: Int, maxNumberOfItems: Int) throws -> [any IStorageItem] {
        let patterns = try patterns()
        var results: [any IStorageItem] = []
        var skip = max(0, startIndex)
        guard maxNumberOfItems > 0 else { return [] }
        for item in items {
            try Task.checkCancellation()
            let range = NSRange(item.name.startIndex..., in: item.name)
            guard patterns.allSatisfy({ $0.firstMatch(in: item.name, range: range) != nil }) else { continue }
            if skip > 0 {
                skip -= 1
            } else {
                results.append(item)
                if results.count == maxNumberOfItems { break }
            }
        }
        return results
    }

    private func patterns() throws -> [NSRegularExpression] {
        let query = applicationSearchFilter + " " + userSearchFilter
        let tokenizer = try NSRegularExpression(pattern: #"(?:[^\s"]|"[^"]*")+"#)
        return try tokenizer.matches(in: query, range: NSRange(query.startIndex..., in: query)).compactMap { match in
            guard let range = Range(match.range, in: query) else { return nil }
            let term = String(query[range])
            let parts = term.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            if parts.count == 2 && !["system.filename", "filename", "name"].contains(parts[0].lowercased()) { return nil }
            let value = parts.last?.replacingOccurrences(of: "\"", with: "") ?? ""
            let pattern = NSRegularExpression.escapedPattern(for: value)
                .replacingOccurrences(of: #"\*"#, with: ".*")
                .replacingOccurrences(of: #"\?"#, with: ".")
            return try NSRegularExpression(pattern: pattern, options: .caseInsensitive)
        }
    }
}

struct BaseStorageItemQueryResult: Sendable {
    let folder: any BaseStorageFolder
    let options: QueryOptions

    func getItemsAsync(startIndex: Int = 0, maxNumberOfItems: Int = .max) async throws -> [any IStorageItem] {
        try await options.filter(folder.getItemsAsync(startIndex: 0, maxItemsToRetrieve: .max),
                                 startIndex: startIndex, maxNumberOfItems: maxNumberOfItems)
    }
}

struct BaseStorageFileQueryResult: Sendable {
    let folder: any BaseStorageFolder
    let options: QueryOptions

    func getFilesAsync(startIndex: Int = 0, maxNumberOfItems: Int = .max) async throws -> [any BaseStorageFile] {
        try await BaseStorageItemQueryResult(folder: folder, options: options).getItemsAsync()
            .compactMap { $0 as? any BaseStorageFile }
            .dropFirst(max(0, startIndex)).prefix(max(0, maxNumberOfItems)).map { $0 }
    }
}

struct BaseStorageFolderQueryResult: Sendable {
    let folder: any BaseStorageFolder
    let options: QueryOptions

    func getFoldersAsync(startIndex: Int = 0, maxNumberOfItems: Int = .max) async throws -> [any BaseStorageFolder] {
        try await BaseStorageItemQueryResult(folder: folder, options: options).getItemsAsync()
            .compactMap { $0 as? any BaseStorageFolder }
            .dropFirst(max(0, startIndex)).prefix(max(0, maxNumberOfItems)).map { $0 }
    }
}

// macOS: separate WinRT system query results -> the same filename query over a SystemStorageFolder.
typealias SystemStorageItemQueryResult = BaseStorageItemQueryResult
typealias SystemStorageFileQueryResult = BaseStorageFileQueryResult
typealias SystemStorageFolderQueryResult = BaseStorageFolderQueryResult
