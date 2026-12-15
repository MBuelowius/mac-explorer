// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class CodePreviewViewModel: BasePreviewModel {
    private nonisolated static let extensions = getDictionary()

    private(set) var textValue: String?

    // macOS: ColorCode's ILanguage -> the language's name; ColorCode has no Mac counterpart, see CodePreview.
    private(set) var codeLanguage: String?

    nonisolated static func isCodeFile(_ extension: String) -> Bool {
        extensions[`extension`] != nil
    }

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        var details: [FileProperty] = []
        do {
            let text = if let textValue { textValue } else { try await Self.readFileAsTextAsync(try previewFile) }
            details.append(Self.getFileProperty("PropertyLineCount", Double(TextPreviewViewModel.lineCount(text))))
            codeLanguage = item.fileExtension.flatMap { Self.extensions[$0.lowercased()] }
            textValue = String(text.prefix(TextPreviewViewModel.textCharacterLimit))
        } catch {
            Self.logger.debug("\(error)")
        }
        return details
    }

    private nonisolated static func getDictionary() -> [String: String] {
        let items = [
            "Aspx": "aspx",
            "AspxCs": "acsx",
            "Cpp": "cpp,c++,cc,cp,cxx,h,h++,hh,hpp,hxx,inc,inl,ino,ipp,re,tcc,tpp",
            "CSharp": "cs,cake,csx,linq",
            "Css": "css,scss",
            "FSharp": "fs,fsi,fsx",
            "Haskell": "hs",
            "Html": "razor,cshtml,vbhtml,svelte",
            "Java": "java",
            "JavaScript": "js,jsx",
            "Php": "php",
            "PowerShell": "pwsh,ps1,psd1,psm1",
            "Typescript": "ts,tsx",
            "VbDotNet": "vb,vbs",
            "Xml": "xml,axml,xaml,xsd,xsl,xslt,xlf"
        ]
        var dictionary: [String: String] = [:]
        for (language, extensions) in items {
            for ext in extensions.split(separator: ",") { dictionary[".\(ext)"] = language }
        }
        return dictionary
    }
}
