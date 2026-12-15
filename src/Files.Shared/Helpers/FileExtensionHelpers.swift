// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum FileExtensionHelpers {
    public static let pictureExtensions = [
        ".jpg", ".jpeg", ".png", ".gif", ".bmp", ".tif", ".tiff", ".webp", ".heic", ".heif", ".avif", ".jxl", ".raw", ".dng"
    ]

    public static let videoExtensions = [
        ".mp4", ".mkv", ".mov", ".avi", ".wmv", ".webm", ".m4v", ".mpg", ".mpeg", ".3gp"
    ]

    public static let audioExtensions = [
        ".mp3", ".flac", ".wav", ".m4a", ".aac", ".ogg", ".opus", ".wma", ".alac", ".aiff"
    ]

    private static let signableTypes: Set<String> = [
        ".aab", ".apk", ".application", ".appx", ".appxbundle", ".arx", ".cab", ".cat", ".cbx",
        ".cpl", ".crx", ".dbx", ".deploy", ".dll", ".doc", ".docm", ".dot", ".dotm", ".drx",
        ".ear", ".efi", ".exe", ".jar", ".js", ".manifest", ".mpp", ".mpt", ".msi", ".msix",
        ".msixbundle", ".msm", ".msp", ".nupkg", ".ocx", ".pot", ".potm", ".ppa", ".ppam", ".pps",
        ".ppsm", ".ppt", ".pptm", ".ps1", ".psm1", ".psi", ".pub", ".sar", ".stl", ".sys", ".vbs",
        ".vdw", ".vdx", ".vsd", ".vsdm", ".vss", ".vssm", ".vst", ".vstm", ".vsto", ".vsix", ".vsx", ".vtx",
        ".vxd", ".war", ".wiz", ".wsf", ".xap", ".xla", ".xlam", ".xls", ".xlsb", ".xlsm", ".xlt",
        ".xltm", ".xlsm", ".xsn"
    ]

    private static let browsableZipExtensions = [".zip", ".7z", ".rar", ".tar", ".gz", ".lzh", ".mrpack", ".jar"]

    public static func hasExtension(_ filePathToCheck: String?, _ extensions: String...) -> Bool {
        guard let path = filePathToCheck, !path.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }

        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
            return false
        }

        let pathExtension = extensionOf(path)
        return extensions.contains { pathExtension.caseInsensitiveCompare($0) == .orderedSame }
    }

    public static func isImageFile(_ path: String?) -> Bool {
        hasExtension(path, ".png", ".bmp", ".jpg", ".jpeg", ".jfif", ".gif", ".tiff", ".tif", ".webp", ".jxr")
    }

    public static func isConvertibleToIcoFile(_ path: String?) -> Bool {
        hasExtension(path, ".png", ".bmp", ".jpg", ".jpeg", ".jfif")
    }

    // macOS: Windows wallpaper format checks -> the original compatibility classifier for imported files.
    public static func isCompatibleToSetAsWindowsWallpaper(_ path: String?) -> Bool {
        hasExtension(path, ".png", ".bmp", ".jpg", ".jpeg", ".jfif", ".gif", ".tiff", ".tif", ".jxr")
    }

    public static func isAudioFile(_ path: String?) -> Bool {
        hasExtension(
            path, ".mp3", ".m4a", ".ogg", ".oga", ".wav", ".wma", ".aac",
            ".adt", ".adts", ".cda", ".flac"
        )
    }

    public static func isVideoFile(_ path: String?) -> Bool {
        hasExtension(
            path, ".avi", ".mp4", ".webm", ".ogg", ".mov", ".qt", ".m4v",
            ".mp4v", ".3g2", ".3gp2", ".3gp", ".3gpp", ".mkv"
        )
    }

    public static func isPowerShellFile(_ path: String?) -> Bool {
        hasExtension(path, ".ps1")
    }

    public static func isBatchFile(_ path: String?) -> Bool {
        hasExtension(path, ".bat")
    }

    // macOS: adds the bzip2 and xz tarballs and streams that bsdtar extracts, common on Unix systems.
    public static func isZipFile(_ path: String?) -> Bool {
        hasExtension(
            path, ".zip", ".msix", ".appx", ".msixbundle", ".appxbundle", ".7z", ".rar",
            ".tar", ".mcpack", ".mcworld", ".mrpack", ".jar", ".gz", ".lzh",
            ".tgz", ".bz2", ".tbz", ".tbz2", ".xz", ".txz"
        )
    }

    public static func isInfFile(_ path: String?) -> Bool {
        hasExtension(path, ".inf")
    }

    public static func isFontFile(_ path: String?) -> Bool {
        hasExtension(path, ".fon", ".otf", ".ttc", ".ttf")
    }

    public static func isShortcutFile(_ path: String?) -> Bool {
        hasExtension(path, ".lnk")
    }

    public static func isWebLinkFile(_ path: String?) -> Bool {
        hasExtension(path, ".url")
    }

    public static func isShortcutOrUrlFile(_ path: String?) -> Bool {
        hasExtension(path, ".lnk", ".url")
    }

    public static func isAhkFile(_ path: String?) -> Bool {
        hasExtension(path, ".ahk")
    }

    public static func isCmdFile(_ path: String?) -> Bool {
        hasExtension(path, ".cmd")
    }

    public static func isMsiFile(_ path: String?) -> Bool {
        hasExtension(path, ".msi")
    }

    public static func isVhdFile(_ path: String?) -> Bool {
        hasExtension(path, ".vhd", ".vhdx")
    }

    public static func isScreenSaverFile(_ path: String?) -> Bool {
        hasExtension(path, ".scr")
    }

    public static func isMediaFile(_ path: String?) -> Bool {
        hasExtension(
            path, ".mp4", ".m4v", ".mp4v", ".3g2", ".3gp2", ".3gp", ".3gpp",
            ".mpg", ".mp2", ".mpeg", ".mpe", ".mpv", ".mkv", ".ogg",
            ".avi", ".wmv", ".mov", ".qt", ".mp3", ".m4a", ".oga",
            ".wav", ".wma", ".aac", ".flac"
        )
    }

    public static func isCertificateFile(_ path: String?) -> Bool {
        hasExtension(path, ".cer", ".crt", ".der", ".pfx")
    }

    public static func isScriptFile(_ path: String?) -> Bool {
        hasExtension(path, ".py", ".ahk", ".bat", ".cmd", ".ps1")
    }

    public static func isSystemFile(_ path: String?) -> Bool {
        hasExtension(path, ".dll", ".exe", ".sys", ".inf")
    }

    public static func isMarkdownFile(_ path: String?) -> Bool {
        hasExtension(path, ".md", ".markdown")
    }

    public static func isTextFile(_ path: String?) -> Bool {
        hasExtension(path, ".txt")
    }

    public static func isRichTextFile(_ path: String?) -> Bool {
        hasExtension(path, ".rtf")
    }

    public static func isPdfFile(_ path: String?) -> Bool {
        hasExtension(path, ".pdf")
    }

    public static func isHtmlFile(_ path: String?) -> Bool {
        hasExtension(path, ".htm", ".html", ".svg")
    }

    public static func isImagePreviewFile(_ path: String?) -> Bool {
        hasExtension(
            path, ".png", ".jpg", ".jpeg", ".jpe", ".jfif", ".bmp", ".dib",
            ".gif", ".tiff", ".tif", ".ico", ".webp", ".jxr", ".wdp"
        )
    }

    public static func isBrowsableZipFile(_ filePath: String?, ext: inout String?) -> Bool {
        ext = filePath.flatMap { path in
            browsableZipExtensions.first { path.lowercased().hasSuffix($0) }
        }
        return ext != nil
    }

    public static func isExecutableFile(_ path: String?, exeOnly: Bool = false) -> Bool {
        exeOnly ? hasExtension(path, ".exe") : hasExtension(path, ".exe", ".bat", ".cmd", ".ahk")
    }

    public static func isSignableFile(_ path: String?, isExtension: Bool = false) -> Bool {
        guard let path else { return false }
        let candidate = isExtension ? path : extensionOf(path)
        return signableTypes.contains(candidate.lowercased())
    }

    private static func extensionOf(_ path: String) -> String {
        guard let name = path.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last,
              let dot = name.lastIndex(of: "."), name.index(after: dot) != name.endIndex else { return "" }
        return String(name[dot...])
    }
}
