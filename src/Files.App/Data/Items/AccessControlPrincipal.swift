// Copyright (c) Files Community
// Licensed under the MIT License.

import Collaboration
import Foundation

// macOS: a Windows SID resolved with LookupAccountSid -> a membership UUID (the ACL qualifier) resolved through the
// Collaboration framework's identity authority. Sid keeps the UUID string.
struct AccessControlPrincipal: Sendable {
    private(set) var principalType = AccessControlPrincipalType.unknown
    private(set) var sid: String?
    private(set) var domain: String?
    private(set) var name: String?
    private(set) var isValid = false

    var glyph: String {
        switch principalType {
        case .user: "person"
        case .group: "person.2"
        case .unknown: "questionmark.circle"
        }
    }

    var displayName: String? { (name ?? "").isEmpty ? sid : name }

    var fullNameHumanized: String? { domain.map { "\(name ?? "") (\($0))" } ?? name }

    init(_ sid: String) {
        if let uuid = UUID(uuidString: sid), let identity = CBIdentity(uniqueIdentifier: uuid, authority: .default()) {
            self.init(identity)
        } else {
            self.init(unresolved: sid)
        }
    }

    private init(unresolved sid: String) {
        self.sid = sid.isEmpty ? nil : sid
    }

    init(_ identity: CBIdentity) {
        sid = identity.uniqueIdentifier.uuidString
        principalType = identity is CBGroupIdentity ? .group : identity is CBUserIdentity ? .user : .unknown
        // macOS: the computer name as domain -> the account's short name, shown beside its full name.
        name = identity.fullName
        domain = identity.posixName == identity.fullName ? nil : identity.posixName
        isValid = true
    }

    init(uid: uid_t) {
        if let identity = CBUserIdentity(posixUID: uid, authority: .default()) { self.init(identity) } else { self.init(unresolved: "\(uid)") }
    }

    init(gid: gid_t) {
        if let identity = CBGroupIdentity(posixGID: gid, authority: .default()) { self.init(identity) } else { self.init(unresolved: "\(gid)") }
    }
}
