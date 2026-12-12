// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation
import UniformTypeIdentifiers

protocol BaseStorageFile: IBaseStorageFile {
    var file: MacOSFile? { get }
}

extension BaseStorageFile {
    var storable: MacOSStorable? { file }

    var fileType: String {
        let fileExtension = (name as NSString).pathExtension
        return fileExtension.isEmpty ? "" : "." + fileExtension
    }

    var contentType: String {
        UTType(filenameExtension: String(fileType.dropFirst()))?.preferredMIMEType ?? "application/octet-stream"
    }

    var displayType: String {
        file?.displayType ?? FileTypesHelper.getLocalizedTypeName(fileType) ?? "File".getLocalizedResource()
    }

    // macOS: random access and sequential WinRT streams -> Foundation FileHandle and InputStream.
    func openAsync(_ accessMode: FileAccess) async throws -> FileHandle {
        guard let file else { throw CocoaError(.featureUnsupported) }
        return try await file.openStreamAsync(accessMode)
    }

    func openReadAsync() async throws -> StreamWithContentType {
        try Task.checkCancellation()
        guard let url, let stream = InputStream(url: url) else { throw CocoaError(.fileReadUnknown) }
        return StreamWithContentType(stream: stream, contentType: contentType)
    }

    @concurrent
    func readDataAsync(maxLength: Int? = nil) async throws -> Data {
        guard let maxLength else {
            guard let url else { throw CocoaError(.featureUnsupported) }
            try Task.checkCancellation()
            return try Data(contentsOf: url)
        }
        guard maxLength > 0 else { return Data() }
        let handle = try await openAsync(.read)
        defer { try? handle.close() }
        return try handle.read(upToCount: maxLength) ?? Data()
    }

    func readTextAsync(maxLength: Int = -1) async throws -> String {
        let data = try await readDataAsync(maxLength: maxLength < 0 ? nil : maxLength)
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) {
            return text
        }
        return String(decoding: data.starts(with: [0xEF, 0xBB, 0xBF]) ? data.dropFirst(3) : data, as: UTF8.self)
    }

    func writeTextAsync(_ text: String) async throws {
        try await writeBytesAsync(Data(text.utf8))
    }

    @concurrent
    func writeBytesAsync(_ bytes: Data) async throws {
        guard let url else { throw CocoaError(.featureUnsupported) }
        try Task.checkCancellation()
        try bytes.write(to: url, options: .atomic)
    }

    static func getFileFromPathAsync(_ path: String) async throws -> (any BaseStorageFile)? {
        try await SystemStorageFile.fromPathAsync(path)
    }
}
