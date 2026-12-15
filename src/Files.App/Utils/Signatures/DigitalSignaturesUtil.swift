// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Security

// macOS: Authenticode and catalog signatures read through WinTrust and CryptoAPI -> the code signature that
// SecStaticCode reads from apps, frameworks, Mach-O files and disk images. A file has one signature, not a list.
enum DigitalSignaturesUtil {
    @concurrent
    static func loadItemSignatures(_ filePath: String) async -> [SignatureInfoItem] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: filePath) as CFURL, [], &code) == errSecSuccess, let code else { return [] }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any],
              let certificates = info[kSecCodeInfoCertificates as String] as? [SecCertificate], !certificates.isEmpty else { return [] }

        let chain = certificates.enumerated().map { index, certificate in
            certNode(certificate, issuer: certificates[min(index + 1, certificates.count - 1)])
        }
        // Verified as WinVerifyTrust means it: the code is intact and its chain ends at a trusted anchor, so a
        // self-signed certificate with a convincing name does not pass.
        var requirement: SecRequirement?
        SecRequirementCreateWithString("anchor trusted" as CFString, [], &requirement)
        let verified = SecStaticCodeCheckValidity(
            code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess
        let signingTime = (info[kSecCodeInfoTimestamp as String] ?? info[kSecCodeInfoTime as String]) as? Date
        let leaf = chain[0]
        return [SignatureInfoItem(
            version: leaf.version, issuedBy: leaf.issuedBy, issuedTo: leaf.issuedTo, validFromTimestamp: leaf.validFrom,
            validToTimestamp: leaf.validTo, verifiedTimestamp: signingTime.map(format) ?? "", verified: verified,
            signChain: chain, certificates: certificates.map { SecCertificateCopyData($0) as Data })]
    }

    private static func certNode(_ certificate: SecCertificate, issuer: SecCertificate) -> CertNodeInfoItem {
        let keys = [kSecOIDX509V1Version, kSecOIDX509V1ValidityNotBefore, kSecOIDX509V1ValidityNotAfter] as CFArray
        let values = SecCertificateCopyValues(certificate, keys, nil) as? [String: [String: Any]] ?? [:]
        func date(_ key: CFString) -> String {
            (values[key as String]?[kSecPropertyKeyValue as String] as? NSNumber)
                .map { format(Date(timeIntervalSinceReferenceDate: $0.doubleValue)) } ?? ""
        }
        return CertNodeInfoItem(
            issuedTo: SecCertificateCopySubjectSummary(certificate) as String? ?? "",
            issuedBy: SecCertificateCopySubjectSummary(issuer) as String? ?? "",
            version: values[kSecOIDX509V1Version as String]?[kSecPropertyKeyValue as String] as? String ?? "",
            validFrom: date(kSecOIDX509V1ValidityNotBefore), validTo: date(kSecOIDX509V1ValidityNotAfter))
    }

    private static func format(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}
