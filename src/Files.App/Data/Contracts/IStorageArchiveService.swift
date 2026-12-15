// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import Foundation

@MainActor
protocol IStorageArchiveService: AnyObject {
    func canCompress(_ items: [ListedItem]) -> Bool
    func canDecompress(_ items: [ListedItem]) -> Bool
    func compressAsync(_ compressionModel: any ICompressArchiveModel) async -> Bool
    func isCompressionInProgress(_ archivePath: String) -> Bool
    var compressionCompleted: PassthroughSubject<String, Never> { get }
    // macOS: System.Text.Encoding -> an iconv charset name passed to bsdtar's hdrcharset option.
    func decompressAsync(_ archiveFilePath: String, _ destinationFolderPath: String, password: String, encoding: String?) async -> Bool
    func generateArchiveNameFromItems(_ items: [ListedItem]) -> String
    func isEncryptedAsync(_ archiveFilePath: String) async -> Bool
    func isEncodingUndeterminedAsync(_ archiveFilePath: String) async -> Bool
    func detectEncodingAsync(_ archiveFilePath: String) async -> String?
    // macOS: GetSevenZipExtractorAsync -> the archive's entries as bsdtar lists them.
    func getArchiveFileDataAsync(_ archiveFilePath: String) async throws -> [ArchiveFileInfo]
}
