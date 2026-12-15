// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
protocol ICompressArchiveModel: AnyObject {
    var archivePath: String { get set }
    var directory: String { get }
    var fileName: String { get }
    var password: String { get }
    var sources: [String] { get }
    var fileFormat: ArchiveFormats { get }
    var compressionLevel: ArchiveCompressionLevels { get }
    var splittingSize: ArchiveSplittingSizes { get }
    var dictionarySize: ArchiveDictionarySizes { get }
    var wordSize: ArchiveWordSizes { get }
    var cpuThreads: Int { get }
    // macOS: IProgress<StatusCenterItemProgressModel> and the CancellationToken -> one cancellable Foundation Progress.
    var progress: Progress? { get set }
    var isCancelled: Bool { get }
    func getArchivePath(_ suffix: String) -> String
    func runCreationAsync() async -> Bool
}
