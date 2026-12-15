// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: upstream resolves StatusCenterViewModel statically from Ioc; the view model is passed in so tests and the app
// host each use their own instance. Upstream's four near-identical branches per card become one resource lookup.
@MainActor
enum StatusCenterHelper {
    private static func suffix(_ status: ReturnResult, canceled: String = "Canceled") -> String {
        switch status {
        case .cancelled: canceled
        case .inProgress: "InProgress"
        case .success: "Complete"
        default: "Failed"
        }
    }

    private static func normalized(_ status: ReturnResult) -> ReturnResult {
        [.cancelled, .inProgress, .success].contains(status) ? status : .failed
    }

    // A cancel handler is attached only to in-progress cards, as upstream creates a CancellationTokenSource only for them.
    private static func addCard(_ viewModel: StatusCenterViewModel, _ name: String, subHeader: Bool, _ status: ReturnResult,
                                _ operation: FileOperationType, source: [String]?, destination: [String]?,
                                canProvideProgress: Bool, itemsCount: Int64, totalSize: Int64,
                                cancel: (() -> Void)?, canceledSuffix: String = "Canceled") -> StatusCenterItem {
        let status = normalized(status)
        let resource = "StatusCenter_\(name)\(suffix(status, canceled: canceledSuffix))"
        return viewModel.addItem(
            headerResource: "\(resource)_Header", subHeaderResource: subHeader ? "\(resource)_SubHeader" : "",
            status: status, operation: operation, source: source, destination: destination,
            canProvideProgress: canProvideProgress, itemsCount: itemsCount, totalSize: totalSize,
            cancelOperation: status == .inProgress ? cancel : nil)
    }

    static func addCard_Copy(_ viewModel: StatusCenterViewModel, _ returnStatus: ReturnResult, source: [String],
                             destination: [String], itemsCount: Int64 = 0, totalSize: Int64 = 0,
                             cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Copy", subHeader: true, returnStatus, .copy, source: source, destination: destination,
                canProvideProgress: true, itemsCount: itemsCount, totalSize: totalSize, cancel: cancel)
    }

    static func addCard_Move(_ viewModel: StatusCenterViewModel, _ returnStatus: ReturnResult, source: [String],
                             destination: [String], itemsCount: Int64 = 0, totalSize: Int64 = 0,
                             cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Move", subHeader: true, returnStatus, .move, source: source, destination: destination,
                canProvideProgress: true, itemsCount: itemsCount, totalSize: totalSize, cancel: cancel)
    }

    static func addCard_Recycle(_ viewModel: StatusCenterViewModel, _ returnStatus: ReturnResult, source: [String]?,
                                itemsCount: Int64 = 0, totalSize: Int64 = 0, cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Delete", subHeader: false, returnStatus, .recycle, source: source, destination: nil,
                canProvideProgress: true, itemsCount: itemsCount, totalSize: totalSize, cancel: cancel)
    }

    static func addCard_Delete(_ viewModel: StatusCenterViewModel, _ returnStatus: ReturnResult, source: [String]?,
                               itemsCount: Int64 = 0, totalSize: Int64 = 0, cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Delete", subHeader: normalized(returnStatus) == .failed, returnStatus, .delete, source: source,
                destination: nil, canProvideProgress: true, itemsCount: itemsCount, totalSize: totalSize, cancel: cancel)
    }

    static func addCard_Compress(_ viewModel: StatusCenterViewModel, source: [String], destination: [String],
                                 _ returnStatus: ReturnResult, itemsCount: Int64 = 0, totalSize: Int64 = 0,
                                 cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Compress", subHeader: true, returnStatus, .compressed, source: source, destination: destination,
                canProvideProgress: normalized(returnStatus) == .inProgress, itemsCount: itemsCount, totalSize: totalSize,
                cancel: cancel)
    }

    static func addCard_Decompress(_ viewModel: StatusCenterViewModel, source: [String], destination: [String],
                                   _ returnStatus: ReturnResult, itemsCount: Int64 = 0, totalSize: Int64 = 0,
                                   cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Decompress", subHeader: true, returnStatus, .extract, source: source, destination: destination,
                canProvideProgress: normalized(returnStatus) == .inProgress, itemsCount: itemsCount, totalSize: totalSize,
                cancel: cancel)
    }

    // Accurate progress isn't reported for emptying the Trash.
    static func addCard_EmptyRecycleBin(_ viewModel: StatusCenterViewModel, _ returnStatus: ReturnResult,
                                        itemsCount: Int64 = 0, totalSize: Int64 = 0,
                                        cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "EmptyRecycleBin", subHeader: normalized(returnStatus) == .failed, returnStatus, .delete,
                source: nil, destination: nil, canProvideProgress: false, itemsCount: itemsCount, totalSize: totalSize,
                cancel: cancel, canceledSuffix: "Cancel")
    }

    static func addCard_GitOperation(_ viewModel: StatusCenterViewModel, _ operationKind: GitStatusCenterOperationKind,
                                     repositoryPath: String, _ returnStatus: ReturnResult, canProvideProgress: Bool = false,
                                     operationTarget: String? = nil, itemsCount: Int64 = 0,
                                     cancel: (() -> Void)? = nil) -> StatusCenterItem {
        addCard(viewModel, "Git\(operationKind.rawValue)", subHeader: operationKind == .clone, returnStatus, .git,
                source: operationTarget.map { [$0] }, destination: [repositoryPath],
                canProvideProgress: returnStatus == .inProgress && canProvideProgress, itemsCount: itemsCount,
                totalSize: 0, cancel: cancel)
    }

    static func addCard_InstallFont(_ viewModel: StatusCenterViewModel, _ returnStatus: ReturnResult, source: [String],
                                    itemsCount: Int64 = 0, totalSize: Int64 = 0) -> StatusCenterItem {
        addCard(viewModel, "InstallFont", subHeader: true, returnStatus, .installFont, source: source, destination: nil,
                canProvideProgress: false, itemsCount: itemsCount, totalSize: totalSize, cancel: nil)
    }

    static func addCard_Prepare(_ viewModel: StatusCenterViewModel) -> StatusCenterItem {
        viewModel.addItem(headerResource: "StatusCenter_Prepare_Header", subHeaderResource: "", status: .inProgress,
                          operation: .prepare, source: nil, destination: nil, canProvideProgress: false)
    }

    static func updateCardStrings(_ card: StatusCenterItem) {
        var sourcePath = ""
        var destinationPath = ""
        var sourceFileName = ""
        var sourceDirName = ""
        var destinationDirName = ""

        // A dragged item may have no parent directory (files-community/Files#13590).
        if let first = card.source?.first {
            sourcePath = (first as NSString).deletingLastPathComponent
            if card.sourceDirectoryName == nil { card.sourceDirectoryName = getDirectoryDisplayName(sourcePath) }
            sourceDirName = card.sourceDirectoryName ?? ""
            sourceFileName = (first as NSString).lastPathComponent
        }
        if let first = card.destination?.first {
            destinationPath = (first as NSString).deletingLastPathComponent
            if card.destinationDirectoryName == nil { card.destinationDirectoryName = getDirectoryDisplayName(destinationPath) }
            destinationDirName = card.destinationDirectoryName ?? ""
        }

        let count = Int(card.totalItemsCount)
        let header = card.headerStringResource ?? ""
        let subHeader = card.subHeaderStringResource ?? ""
        func text(_ resource: String, _ counts: [Int], _ strings: String...) -> String {
            resource.isEmpty ? "" : format(resource, counts, strings)
        }

        switch card.operation {
        case .copy, .move, .delete:
            let discovering = card.isDiscovering && card.totalItemsCount > 0 && card.isInProgress
            let target = card.operation == .delete ? sourceDirName : destinationDirName
            card.header = discovering ? text("StatusCenter_CopyDiscovery_Header", [count]) : text(header, [count], target)
            card.subHeader = card.operation == .delete
                ? text(subHeader, [count], sourcePath)
                : text(subHeader, [count], sourcePath, destinationPath)
        case .recycle:
            card.header = text(header, [count], sourceDirName)
            card.subHeader = text(subHeader, [count], sourcePath)
        case .extract:
            card.header = text(header, [], sourceFileName, destinationDirName)
            card.subHeader = text(subHeader, [], sourceFileName, sourcePath, destinationPath)
        case .compressed:
            card.header = text(header, [count], destinationDirName)
            card.subHeader = text(subHeader, [count], sourcePath, destinationPath)
        case .git:
            let operationTarget = card.source?.first
            let repositoryPath = card.destination?.first ?? ""
            let isClone = header.hasPrefix("StatusCenter_GitClone")
            let displayPath = isClone ? (repositoryPath as NSString).deletingLastPathComponent : repositoryPath
            let name = (displayPath as NSString).lastPathComponent
            let repositoryName = name.isEmpty ? displayPath : name
            card.header = operationTarget.map { text(header, [], $0, repositoryName) } ?? text(header, [], repositoryName)
            card.subHeader = isClone ? text(subHeader, [count], operationTarget ?? "", displayPath) : ""
        case .installFont:
            card.header = text(header, [count])
            card.subHeader = text(subHeader, [count], sourcePath)
        default:
            break
        }
    }

    // Resources take their counts first and their strings after them, so the strings fill the next placeholders.
    static func format(_ resource: String, _ counts: [Int], _ strings: String...) -> String {
        format(resource, counts, strings)
    }

    private static func format(_ resource: String, _ counts: [Int], _ strings: [String]) -> String {
        var result = resource.getLocalizedFormatResource(counts)
        for (index, string) in strings.enumerated() {
            result = result.replacingOccurrences(of: "{\(counts.count + index)}", with: string)
        }
        return result
    }

    // macOS: desktop.ini localized names -> FileManager's display name, skipped on network volumes that may block.
    static func getDirectoryDisplayName(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent
        let isLocal = (try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) ?? false
        return isLocal ? FileManager.default.displayName(atPath: path) : name
    }
}

extension StatusCenterHelper {
    // Upstream's FilesystemHelpers pattern: an in-progress card whose progress model feeds the operation, replaced by a
    // card with the result when it ends. Canceling the card cancels the Task that runs the operation.
    // macOS: CancellationTokenSource -> Task cancellation.
    @discardableResult
    static func runOperation(
        _ viewModel: StatusCenterViewModel,
        _ addCard: (StatusCenterViewModel, ReturnResult, Int64, Int64, (() -> Void)?) -> StatusCenterItem,
        _ operation: @escaping @MainActor (StatusCenterItemProgressModel) async throws -> Void
    ) async throws -> ReturnResult {
        let start = ContinuousClock.now
        var task: Task<Void, any Error>?
        let card = addCard(viewModel, .inProgress, 0, 0, { task?.cancel() })
        let progress = StatusCenterItemProgressModel(card.progressEventSource, status: .inProgress)
        let running = Task { try await operation(progress) }
        task = running
        var failure: (any Error)?
        let result: ReturnResult
        do {
            try await running.value
            result = .success
        } catch is CancellationError {
            result = .cancelled
        } catch {
            result = .failed
            failure = error
        }
        viewModel.removeItem(card)
        let totals = progress.current
        _ = addCard(viewModel, result, totals.itemsCount, totals.totalSize, nil)
        viewModel.notifyOperationCompletion(result, elapsed: start.duration(to: .now))
        if let failure { throw failure }
        return result
    }
}
