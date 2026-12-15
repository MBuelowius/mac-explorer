// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import NetFS
import Security
import UniformTypeIdentifiers

// macOS: IFileOpenDialog, IFileSaveDialog and WNetConnectionDialog1 -> NSOpenPanel, NSSavePanel, and a server
// address sheet that mounts the share with NetFS. Credentials come from the Keychain (where Finder keeps them too)
// or from the credential dialog, and are saved to the Keychain once the mount succeeds.
@MainActor
final class WindowsDialogService: ICommonDialogService {
    func openFileOpenDialog(pickFoldersOnly: Bool, filters: [String], defaultFolder: URL?) -> String? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = pickFoldersOnly
        panel.canChooseFiles = !pickFoldersOnly
        panel.canCreateDirectories = true
        panel.directoryURL = defaultFolder
        if !filters.isEmpty { panel.allowedContentTypes = filters.compactMap { UTType(filenameExtension: $0) } }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    func openFileSaveDialog(pickFoldersOnly: Bool, filters: [String], defaultFolder: URL?) -> String? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.directoryURL = defaultFolder
        if !filters.isEmpty { panel.allowedContentTypes = filters.compactMap { UTType(filenameExtension: $0) } }
        return panel.runModal() == .OK ? panel.url?.path : nil
    }

    func openNetworkConnectionDialog() async -> Bool {
        guard let url = await requestServerAddress() else { return false }
        let host = url.host() ?? ""
        let credentials = Self.savedCredentials(url)
        var status = await Self.mountAsync(url, credentials?.user, credentials?.password)
        if status == EAUTH || status == EACCES || status == EPERM {
            let viewModel = CredentialDialogViewModel()
            viewModel.userName = credentials?.user ?? NSUserName()
            viewModel.canBeAnonymous = true
            viewModel.isWrongPassword = credentials != nil
            viewModel.passwordValidator = { [weak viewModel] password in
                let user = viewModel?.isAnonymous == true ? nil : viewModel?.userName
                status = await Self.mountAsync(url, user, password)
                return status == 0 || status == EEXIST
            }
            guard await Ioc.default.getRequiredService(IDialogService.self).showDialogAsync(viewModel) == .primary else { return false }
            if viewModel.isAnonymous {
                status = await Self.mountAsync(url, nil, nil, asGuest: true)
            } else if let user = viewModel.userName, let password = viewModel.password {
                Self.saveCredentials(url, user, password)
            }
        }
        guard status == 0 || status == EEXIST else {
            _ = await DialogDisplayHelper.showDialogAsync(
                "MacOS.ConnectToServer".getLocalizedResource(),
                (NSError(domain: NSPOSIXErrorDomain, code: Int(status)).localizedDescription) + " (\(host))")
            return false
        }
        return true
    }

    private func requestServerAddress() async -> URL? {
        let address = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        address.placeholderString = "smb://server/share"
        address.setAccessibilityLabel("Address".getLocalizedResource())
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = "MacOS.ConnectToServer".getLocalizedResource()
        viewModel.subtitleText = "MacOS.ConnectToServerDescription".getLocalizedResource()
        viewModel.primaryButtonText = "MacOS.Connect".getLocalizedResource()
        viewModel.closeButtonText = "Cancel".getLocalizedResource()
        viewModel.dynamicButtons = [.primary, .cancel]
        viewModel.displayControl = address
        viewModel.displayControlOnLoaded = { _ in address.window?.makeFirstResponder(address) }
        _ = await DynamicDialog(viewModel).showAsync()
        guard viewModel.dynamicResult == .primary else { return nil }
        let input = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = Self.serverURL(input) else {
            _ = await DialogDisplayHelper.showDialogAsync("MacOS.ConnectToServer".getLocalizedResource(),
                                                          CocoaError(.fileReadUnsupportedScheme).localizedDescription)
            return nil
        }
        return url
    }

    nonisolated static func serverURL(_ input: String) -> URL? {
        guard let url = URL(string: input), let scheme = url.scheme?.lowercased(), ["smb", "afp", "nfs"].contains(scheme),
              let host = url.host(), !host.isEmpty else { return nil }
        return url
    }

    // Returns 0 or a POSIX error; EEXIST means the share is already mounted.
    @concurrent private static func mountAsync(_ url: URL, _ user: String?, _ password: String?, asGuest: Bool = false) async -> Int32 {
        let openOptions = NSMutableDictionary(dictionary: [kNAUIOptionKey: kNAUIOptionNoUI])
        if asGuest { openOptions[kNetFSUseGuestKey] = true }
        var mountPoints: Unmanaged<CFArray>?
        let status = NetFSMountURLSync(url as CFURL, nil, user as CFString?, password as CFString?, openOptions, nil, &mountPoints)
        mountPoints?.release()
        return status
    }

    private static func keychainQuery(_ url: URL) -> [CFString: Any] {
        let protocolValue = url.scheme?.lowercased() == "afp" ? kSecAttrProtocolAFP : kSecAttrProtocolSMB
        return [kSecClass: kSecClassInternetPassword, kSecAttrServer: url.host() ?? "", kSecAttrProtocol: protocolValue]
    }

    // NFS authenticates by host and has no Keychain protocol, so it keeps no credentials.
    private static func savedCredentials(_ url: URL) -> (user: String, password: String)? {
        guard url.scheme?.lowercased() != "nfs" else { return nil }
        var query = keychainQuery(url)
        query[kSecReturnAttributes] = true
        query[kSecReturnData] = true
        query[kSecMatchLimit] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let attributes = item as? [CFString: Any],
              let user = attributes[kSecAttrAccount] as? String, let data = attributes[kSecValueData] as? Data else { return nil }
        return (user, String(decoding: data, as: UTF8.self))
    }

    private static func saveCredentials(_ url: URL, _ user: String, _ password: String) {
        guard url.scheme?.lowercased() != "nfs" else { return }
        var query = keychainQuery(url)
        query[kSecAttrAccount] = user
        let update = [kSecValueData: Data(password.utf8)] as CFDictionary
        if SecItemUpdate(query as CFDictionary, update) == errSecItemNotFound {
            query[kSecValueData] = Data(password.utf8)
            query[kSecAttrLabel] = url.host() ?? ""
            SecItemAdd(query as CFDictionary, nil)
        }
    }
}
