// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

struct InfoPaneTests {
    @Test func markdownEscapesRawHtmlOutsideCode() {
        let markdown = "<b>bold</b> `<i>`\n```\n<div>\n```\nx < y"
        #expect(MarkdownPreviewViewModel.escapeRawHtml(markdown) == "&lt;b>bold&lt;/b> `<i>`\n```\n<div>\n```\nx &lt; y")
    }

    @Test func textCountsAndBinarySniff() {
        let text = "one two\n\nthree  four\n"
        #expect(TextPreviewViewModel.lineCount(text) == 4)
        #expect(TextPreviewViewModel.wordCount(text) == 4)
        #expect(TextPreviewViewModel.isBinaryFile("ab\0\0\0\0cd"))
        #expect(!TextPreviewViewModel.isBinaryFile("ab\0cd"))
    }

    @Test func codeFilesFollowUpstreamTable() {
        #expect(CodePreviewViewModel.isCodeFile(".cs"))
        #expect(CodePreviewViewModel.isCodeFile(".tsx"))
        #expect(CodePreviewViewModel.isCodeFile(".xaml"))
        #expect(!CodePreviewViewModel.isCodeFile(".swift"))
        #expect(!CodePreviewViewModel.isCodeFile(".txt"))
    }

    @Test func archiveListingCountsFilesFoldersAndSize() {
        let listing = """
        drwxr-xr-x  0 0      0           0 Dec 15 10:00 docs/
        -rw-r--r--  0 0      0        1200 Dec 15 10:00 docs/read me.txt
        -rw-r--r--  0 user   staff      34 Dec 15 10:00 a.txt
        """
        let summary = ArchivePreviewViewModel.parseListing(listing)
        #expect(summary == .init(filesCount: 3, fileCount: 2, totalSize: 1234))
        #expect(summary.folderCount == 1)
    }

    @Test func archiveListingReadsRealZip() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory.appending(component: "folder/sub"), withIntermediateDirectories: true)
        try Data(count: 100).write(to: directory.appending(component: "folder/sub/a.bin"))
        let archive = directory.appending(component: "test.zip")
        let ditto = try Process.run(URL(fileURLWithPath: "/usr/bin/ditto"), arguments: ["-c", "-k", "--norsrc", "--noextattr", "--noacl", directory.appending(component: "folder").path, archive.path])
        ditto.waitUntilExit()
        let bsdtar = Process()
        let output = Pipe()
        bsdtar.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        bsdtar.arguments = ["-tvf", archive.path]
        bsdtar.standardOutput = output
        try bsdtar.run()
        let listing = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let summary = ArchivePreviewViewModel.parseListing(listing)
        #expect(summary.fileCount == 1)
        #expect(summary.totalSize == 100)
    }

    @Test func displayFunctionsFormatLikeUpstream() {
        #expect(FileProperty.timeSpanToString(3725.9) == "01:02:05")
        #expect(FileProperty.formatEncodingBitrate(320_000) == "320 kbps")
        #expect(FileProperty.formatEncodingBitrate(2_000_000) == "2 Mbps")
        #expect(FileProperty.displayFuncs["AddISO"]?(200.0) == "ISO-200")
        #expect(FileProperty.displayFuncs["RoundDouble"]?(71.6) == "72")
    }

    @Test func cssTokenizerMarksCommentsStringsKeywordsAndProperties() {
        let runs = CssPreviewRenderer.tokenize("@media x {\n a: \"s\"; /* c\n d */ b\n}")
        let kinds = runs.map { "\($0.kind):\($0.text)" }
        #expect(kinds == [
            "keyword:@media", "plain: x {\n ", "property:a", "plain:: ", "string:\"s\"", "plain:; ",
            "comment:/* c", "plain:\n", "comment: d */", "plain: b\n}"
        ])
    }

    @Test func gitDetailsReadOriginAndBranch() {
        #expect(FolderPreviewViewModel.branchName(head: "ref: refs/heads/feature/x\n") == "feature/x")
        #expect(FolderPreviewViewModel.branchName(head: "0123abcd\n") == nil)
        let config = "[core]\n\tbare = false\n[remote \"origin\"]\n\turl = git@github.com:owner/repo.git\n"
        #expect(FolderPreviewViewModel.originRepositoryName(config: config) == "repo")
    }

    @Test func quickLookHandlesDeclaredTypesOnly() {
        #expect(ShellPreviewViewModel.findPreviewHandlerFor(".pdf"))
        #expect(!ShellPreviewViewModel.findPreviewHandlerFor(".zzqqxy"))
    }
}
