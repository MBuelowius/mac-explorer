// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class TextPreviewViewModel: BasePreviewModel {
    // Constants.PreviewPane
    nonisolated static let textCharacterLimit = 10_000
    nonisolated static let tryLoadAsTextSizeLimit: Int64 = 500_000

    private(set) var textValue: String?

    init(_ item: ListedItem, textValue: String? = nil) {
        self.textValue = textValue
        super.init(item)
    }

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        var details: [FileProperty] = []
        do {
            let text = if let textValue { textValue } else { try await Self.readFileAsTextAsync(try previewFile) }
            details.append(Self.getFileProperty("PropertyLineCount", Double(Self.lineCount(text))))
            details.append(Self.getFileProperty("PropertyWordCount", Double(Self.wordCount(text))))
            textValue = String(text.prefix(Self.textCharacterLimit))
        } catch {
            Self.logger.debug("\(error)")
        }
        return details
    }

    nonisolated static func lineCount(_ text: String) -> Int {
        text.split(separator: "\n", omittingEmptySubsequences: false).count
    }

    nonisolated static func wordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0 == " " || $0 == "\n" }).count
    }

    nonisolated static func isBinaryFile(_ text: String) -> Bool {
        text.contains("\0\0\0\0")
    }

    static func tryLoadAsTextAsync(_ item: ListedItem) async -> TextPreview? {
        guard !excludedExtensions(item.fileExtension?.lowercased()),
              item.fileSizeBytes > 0, item.fileSizeBytes <= tryLoadAsTextSizeLimit,
              let path = item.itemPath,
              let text = try? await readFileAsTextAsync(URL(fileURLWithPath: path)),
              !isBinaryFile(text) else { return nil }
        let model = TextPreviewViewModel(item, textValue: text)
        guard (try? await model.loadAsync()) != nil else { return nil }
        return TextPreview(model)
    }

    private static func excludedExtensions(_ extension: String?) -> Bool {
        `extension` == ".iso"
    }
}
