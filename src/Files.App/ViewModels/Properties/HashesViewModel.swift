// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesShared
import Observation

@MainActor
@Observable
final class HashesViewModel {
    enum InfoBarSeverity { case success, error }

    @ObservationIgnored private let userSettingsService: any IUserSettingsService

    let hashes = ["CRC32", "MD5", "SHA1", "SHA256", "SHA384", "SHA512"].map { HashInfoItem(algorithm: $0) }
    private(set) var showHashes: [String: Bool]

    private let item: ListedItem
    // macOS: the CancellationTokenSource -> the calculation Tasks, cancelled in dispose().
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []

    var hashInput: String? {
        didSet { onHashInputTextChanged() }
    }
    private(set) var infoBarSeverity = InfoBarSeverity.error
    private(set) var infoBarTitle: String?
    var isInfoBarOpen: Bool { !(hashInput ?? "").isEmpty }

    init(_ item: ListedItem, userSettingsService: any IUserSettingsService = Ioc.default.getRequiredService(IUserSettingsService.self)) {
        self.item = item
        self.userSettingsService = userSettingsService
        // Default settings
        showHashes = ["CRC32": true, "MD5": true, "SHA1": true, "SHA256": true, "SHA384": false, "SHA512": false]
            .merging(userSettingsService.generalSettingsService.showHashesDictionary ?? [:]) { _, saved in saved }
        hashes.filter { showHashes[$0.algorithm] == true }.forEach { toggleIsEnabled($0.algorithm) }
    }

    func toggleIsEnabled(_ algorithm: String) {
        guard let hashInfoItem = hashes.first(where: { $0.algorithm == algorithm }) else { return }
        hashInfoItem.isEnabled.toggle()

        if showHashes[algorithm] != hashInfoItem.isEnabled {
            showHashes[algorithm] = hashInfoItem.isEnabled
            userSettingsService.generalSettingsService.showHashesDictionary = showHashes
        }

        // Don't calculate hashes for online files
        if [.fileOnline, .folderOnline].contains(item.syncStatusUI.syncStatus) {
            hashInfoItem.hashValue = "CalculationOnlineFileHashError".getLocalizedResource()
            return
        }

        guard hashInfoItem.hashValue == nil, hashInfoItem.isEnabled, let itemPath = item.itemPath else { return }
        hashInfoItem.isCalculating = true
        tasks.append(Task {
            do {
                hashInfoItem.hashValue = try await Self.calculateHash(algorithm, itemPath)
                hashInfoItem.isCalculated = true
            } catch is CancellationError {
                // not an error
            } catch CocoaError.fileReadNoPermission, CocoaError.fileReadNoSuchFile {
                // macOS: there is no sharing violation for an open file; unreadable or vanished files get this message.
                hashInfoItem.hashValue = "CalculationErrorFileIsOpen".getLocalizedResource()
            } catch {
                hashInfoItem.hashValue = "CalculationError".getLocalizedResource()
            }
            hashInfoItem.isCalculating = false
        })
    }

    @concurrent
    nonisolated static func calculateHash(_ algorithm: String, _ path: String) async throws -> String {
        let stream = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? stream.close() }
        return switch algorithm {
        case "CRC32": try await ChecksumHelpers.createCRC32(stream)
        case "MD5": try await ChecksumHelpers.createMD5(stream)
        case "SHA1": try await ChecksumHelpers.createSHA1(stream)
        case "SHA256": try await ChecksumHelpers.createSHA256(stream)
        case "SHA384": try await ChecksumHelpers.createSHA384(stream)
        case "SHA512": try await ChecksumHelpers.createSHA512(stream)
        default: throw CocoaError(.featureUnsupported)
        }
    }

    func findMatchingAlgorithm(_ hash: String?) -> String {
        guard let hash, !hash.isEmpty else { return "" }
        return hashes.first { $0.hashValue?.caseInsensitiveCompare(hash) == .orderedSame }?.algorithm ?? ""
    }

    private func onHashInputTextChanged() {
        let matchingAlgorithm = findMatchingAlgorithm(hashInput)
        infoBarSeverity = matchingAlgorithm.isEmpty ? .error : .success
        infoBarTitle = matchingAlgorithm.isEmpty
            ? "HashesDoNotMatch".getLocalizedResource()
            : "HashesMatch".getLocalizedFormatResource(matchingAlgorithm)
    }

    func compareFile(_ window: NSWindow) {
        let panel = NSOpenPanel()
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let path = panel.url?.path else {
                self?.hashInput = ""
                return
            }
            self?.tasks.append(Task { [weak self] in
                self?.hashInput = (try? await Self.calculateHash("MD5", path)) ?? ""
            })
        }
    }

    func dispose() {
        tasks.forEach { $0.cancel() }
    }
}
