// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp
@testable import FilesStorage

struct FTPTests {
    @Test @MainActor
    func addressBarLocationsAndBreadcrumbsExcludeCredentials() throws {
        let input = "FTPeS://demo:p%40ss@EXAMPLE.test:2121/pub/old/../Project%20Files/"
        let address = try #require(FTPAddress(input))
        #expect(address.credentials?.user == "demo")
        #expect(address.credentials?.password == "p@ss")
        #expect(address.requiresTLS)
        #expect(address.transferURL == "ftp://example.test:2121/%2Fpub/Project%20Files/")
        let location = try #require(ShellViewModel.location(for: input))
        #expect(location.type == .ftp)
        #expect(location.path == "ftpes://example.test:2121/pub/Project%20Files")
        let crumbs = NavigationToolbarViewModel.pathBoxItems(for: location.path)
        #expect(crumbs.compactMap(\.title) == ["example.test:2121", "pub", "Project Files"])
        #expect(crumbs.compactMap(\.path) == [
            "ftpes://example.test:2121/", "ftpes://example.test:2121/pub", location.path
        ])
        #expect(FTPAddress("ftps://[::1]:990/")?.transferURL == "ftps://[::1]:990/%2F")
    }

    @Test(arguments: [
        "ftp:///folder", "ftp://host:/folder", "ftp://host:65536/folder", "ftp://host:0/folder",
        "ftp://host/path%0d%0aQUIT", "ftp://host/a%2Fb", "ftp://demo:%00@host/",
        "ftp://host%2fother/", "ftp://host%0dother/", "ftp://host/?query"
    ])
    func invalidAddressesAreRejected(_ input: String) {
        #expect(FTPAddress(input) == nil)
    }

    @Test
    func machineListingKeepsRemoteNamesAndMetadata() throws {
        let address = try #require(FTPAddress("ftp://example.test/pub/"))
        let data = Data(("type=cdir; .\r\ntype=pdir; ..\r\ntype=dir; a folder\r\n"
            + "type=file;size=42;modify=20261215103020.5;  #100%.txt\r\n"
            + "type=file;size=1; ../invalid\r\ntype=OS.unix=slink; link\r\n").utf8)
        let entries = try FTPDirectory.parseListing(data, at: address, machineListing: true)
        #expect(entries.map(\.isFolder) == [true, false])
        #expect(entries.map(\.address.path) == [
            "ftp://example.test/pub/a%20folder", "ftp://example.test/pub/%20%23100%25.txt"
        ])
        #expect(entries.last?.size == 42)
        #expect(entries.last?.modified == ISO8601DateFormatter().date(from: "2026-12-15T10:30:20Z"))
        #expect(entries.first?.address.parent?.path == address.path)
    }

    @Test
    func listFallbackRecognizesUnixAndWindowsFormats() throws {
        let address = try #require(FTPAddress("ftp://example.test/"))
        let data = Data(("total 3\r\ndrwxr-xr-x 2 user group 4096 Jan 1 2026 .\r\n"
            + "-rw-r--r-- 1 user group 42 Jan 1 2026 report one.txt\r\n"
            + "12-15-26  04:32PM       <DIR>          Project Files\r\n"
            + "lrwxrwxrwx 1 user group 5 Jan 1 2026 alias -> other\r\n").utf8)
        let entries = try FTPDirectory.parseListing(data, at: address, machineListing: false)
        #expect(entries.map(\.address.name) == ["report one.txt", "Project Files"])
        #expect(entries.map(\.isFolder) == [false, true])
        #expect(entries.first?.size == 42)
        #expect(try FTPDirectory.parseListing(Data("\r\n".utf8), at: address, machineListing: false).isEmpty)
        #expect(throws: FTPDirectory.Failure.unreadableListing) {
            _ = try FTPDirectory.parseListing(Data("unrecognized listing\r\n".utf8), at: address, machineListing: false)
        }
    }
}
