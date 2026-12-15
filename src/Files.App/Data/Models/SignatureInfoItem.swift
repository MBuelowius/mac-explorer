// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import SecurityInterface

struct SignatureInfoItem: Sendable {
    var version = ""
    var issuedBy = ""
    var issuedTo = ""
    var validFromTimestamp = ""
    var validToTimestamp = ""
    var verifiedTimestamp = ""
    var verified = false
    let signChain: [CertNodeInfoItem]
    // macOS: the file name and signature index CryptUIDlgViewSignerInfo needs -> the signer chain's DER data.
    let certificates: [Data]

    var glyph: String { verified ? "checkmark.seal.fill" : "xmark.seal.fill" }

    // macOS: the Windows signer info dialog -> the Keychain certificate sheet.
    @MainActor
    func openDetails(_ window: NSWindow) {
        let chain = certificates.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        guard !chain.isEmpty else { return }
        SFCertificatePanel.shared().beginSheet(for: window, modalDelegate: nil, didEnd: nil, contextInfo: nil,
                                               certificates: chain, showGroup: true)
    }
}
