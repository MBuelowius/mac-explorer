// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Security

// macOS: Windows PasswordVault -> generic passwords in the login Keychain, keyed by the same resource and user names.
enum CredentialsHelpers {
    private static func query(_ resourceName: String, _ username: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: resourceName, kSecAttrAccount as String: username]
    }

    static func savePassword(_ resourceName: String, _ username: String, _ password: String) {
        SecItemDelete(query(resourceName, username) as CFDictionary)
        var item = query(resourceName, username)
        item[kSecValueData as String] = Data(password.utf8)
        SecItemAdd(item as CFDictionary, nil)
    }

    static func deleteSavedPassword(_ resourceName: String, _ username: String) {
        SecItemDelete(query(resourceName, username) as CFDictionary)
    }

    static func getPassword(_ resourceName: String, _ username: String) -> String {
        var item = query(resourceName, username)
        item[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}
