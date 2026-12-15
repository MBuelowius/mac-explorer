// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

// Represents an item for Status Center operation tasks; handles the operation's state and the strings its card shows.
@MainActor
final class StatusCenterItem {
    let changed = PassthroughSubject<Void, Never>()
    // Upstream resolves the view model from Ioc; it is set by StatusCenterViewModel.addItem here.
    weak var viewModel: StatusCenterViewModel?

    var progressPercentage = 0 {
        didSet { progressPercentageText = "\(progressPercentage)%" }
    }
    var header: String?
    // Shown in the tooltip.
    var subHeader: String?
    var message: String?
    var speedText: String?
    private(set) var progressPercentageText: String?
    var currentProcessingItemName: String?
    var isExpanded = false
    // False when the operation can't report proper progress; the card then hides its chevron.
    var isSpeedAndProgressAvailable = false
    // True when the operation was canceled or can't report proper progress.
    var isIndeterminateProgress = false
    // True when the card is in progress and the operation can be canceled.
    var isCancelable = false

    private(set) var fileSystemOperationReturnResult: ReturnResult
    let operation: FileOperationType
    private(set) var itemKind: StatusCenterItemKind = .inProgress
    private(set) var itemIconKind: StatusCenterItemIconKind = .delete
    private(set) var totalSize: Int64
    private(set) var totalItemsCount: Int64
    private(set) var isInProgress = false
    private(set) var isDiscovering = true
    let source: [String]?
    let destination: [String]?
    var sourceDirectoryName: String?
    var destinationDirectoryName: String?
    let headerStringResource: String?
    let subHeaderStringResource: String?
    private(set) var speedGraphValues: [CGPoint] = []
    private(set) var isCancellationRequested = false
    // macOS: CancellationTokenSource -> the cancel handler of the Task that runs the operation.
    private let cancelOperation: (() -> Void)?

    var headerTooltip: String? { (subHeader?.trimmingCharacters(in: .whitespaces).isEmpty ?? true) ? header : subHeader }

    // macOS: Progress<T> posts to the UI thread's synchronization context; DispatchQueue.main keeps reports in order.
    var progressEventSource: @Sendable (StatusCenterItemProgressModel.Snapshot) -> Void {
        { [weak self] value in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.reportProgress(value) } }
        }
    }

    init(headerResource: String, subHeaderResource: String, status: ReturnResult, operation: FileOperationType,
         source: [String]?, destination: [String]?, canProvideProgress: Bool = false, itemsCount: Int64 = 0,
         totalSize: Int64 = 0, cancelOperation: (() -> Void)? = nil) {
        self.cancelOperation = cancelOperation
        header = headerResource.isEmpty ? headerResource : headerResource.getLocalizedResource()
        headerStringResource = headerResource
        subHeader = subHeaderResource.isEmpty ? subHeaderResource : subHeaderResource.getLocalizedResource()
        subHeaderStringResource = subHeaderResource
        fileSystemOperationReturnResult = status
        self.operation = operation
        isCancelable = cancelOperation != nil
        totalItemsCount = itemsCount
        self.totalSize = totalSize
        message = "DiscoveringItems".getLocalizedResource()
        self.source = source
        self.destination = destination

        if operation == .git {
            message = "StatusCenter_GitOperationProgress".getLocalizedFormatResource(0)
            isDiscovering = false
        }

        switch status {
        case .inProgress:
            isSpeedAndProgressAvailable = canProvideProgress && operation != .git
            isInProgress = true
            isIndeterminateProgress = !canProvideProgress
            if operation == .prepare { header = "StatusCenter_PrepareInProgress".getLocalizedResource() }
            itemKind = .inProgress
            itemIconKind = Self.iconKind(for: operation)
        case .success:
            itemKind = .successful
            itemIconKind = .successful
        case .cancelled:
            itemKind = .canceled
            itemIconKind = Self.iconKind(for: operation)
        default:
            itemKind = .error
            itemIconKind = .error
        }

        StatusCenterHelper.updateCardStrings(self)
    }

    private static func iconKind(for operation: FileOperationType) -> StatusCenterItemIconKind {
        switch operation {
        case .extract: .extract
        case .copy: .copy
        case .move: .move
        case .recycle: .recycle
        case .compressed: .compress
        case .git: .git
        case .installFont: .installFont
        default: .delete
        }
    }

    func reportProgress(_ value: StatusCenterItemProgressModel.Snapshot) {
        // The operation has been canceled: update neither the progress value nor the text.
        guard !isCancellationRequested else { return }

        if let status = value.status { fileSystemOperationReturnResult = status.toStatus() }

        if let percentage = value.percentage {
            if Double(progressPercentage) != percentage {
                progressPercentage = Int(percentage)
                switch operation {
                case .git:
                    message = "StatusCenter_GitOperationProgress".getLocalizedFormatResource(Int(percentage))
                case .recycle, .delete, .compressed:
                    message = StatusCenterHelper.format("StatusCenter_ProcessedItems_Header",
                                                        [Int(value.processedItemsCount), Int(value.itemsCount)])
                default:
                    message = StatusCenterHelper.format("StatusCenter_ProcessedSize_Header", [],
                                                        value.processedSize.toSizeString(), value.totalSize.toSizeString())
                }
            }
            if currentProcessingItemName != value.fileName { currentProcessingItemName = value.fileName }
        }

        if totalItemsCount < value.itemsCount { totalItemsCount = value.itemsCount }
        if totalSize < value.totalSize { totalSize = value.totalSize }

        if value.enumerationCompleted && isDiscovering {
            isDiscovering = false
            message = "ProcessingItems".getLocalizedResource()
        }

        StatusCenterHelper.updateCardStrings(self)

        if operation == .git {
            if !isIndeterminateProgress && value.enumerationCompleted { header = "\(header ?? "") (\(progressPercentage)%)" }
            notifyChanges()
            return
        }

        let point: CGPoint
        switch (value.totalSize, value.itemsCount) {
        case (let total, _) where total != 0:
            progressPercentage = min(max(Int(Double(value.processedSize) * 100 / Double(total)), 0), 100)
            speedText = "\(Int64(value.processingSizeSpeed).toSizeString())/s"
            point = CGPoint(x: Double(value.processedSize) * 100 / Double(total), y: value.processingSizeSpeed)
        case (_, let count) where count != 0:
            progressPercentage = min(max(Int(Double(value.processedItemsCount) * 100 / Double(count)), 0), 100)
            speedText = String(format: "%.0f items/s", value.processingItemsCountSpeed)
            point = CGPoint(x: Double(value.processedItemsCount) * 100 / Double(count), y: value.processingItemsCountSpeed)
        default:
            point = CGPoint(x: Double(progressPercentage), y: value.processingItemsCountSpeed)
            speedText = switch (value.processedSize, value.processedItemsCount) {
            case (let size, _) where size != 0: "\(Int64(value.processingSizeSpeed).toSizeString())/s"
            case (_, let count) where count != 0: String(format: "%.0f items/s", value.processingItemsCountSpeed)
            default: "N/A"
            }
        }

        // Debounce so the graph isn't too noisy.
        if speedGraphValues.last.map({ point.x - $0.x > 0.5 }) ?? true { speedGraphValues.append(point) }

        if !isIndeterminateProgress && value.enumerationCompleted { header = "\(header ?? "") (\(progressPercentage)%)" }

        notifyChanges()
    }

    func executeCancelCommand() {
        guard isCancelable else { return }
        isCancellationRequested = true
        cancelOperation?()
        isIndeterminateProgress = true
        isCancelable = false
        isExpanded = false
        isSpeedAndProgressAvailable = false
        header = "\("Canceling".getLocalizedResource()) - \(header ?? "")"
        notifyChanges()
    }

    // Upstream's per-property change notifications plus StatusCenterViewModel.NotifyChanges, which refreshes the toolbar.
    private func notifyChanges() {
        changed.send()
        viewModel?.notifyChanges()
    }
}

extension Int64 {
    func toSizeString() -> String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}
