// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public struct FTPAddress: Sendable {
    public struct Credentials: Sendable {
        let user: String
        let password: String

        public init?(user: String, password: String) {
            guard !user.isEmpty, !user.utf8.contains(where: Self.isCommandDelimiter),
                  !password.utf8.contains(where: Self.isCommandDelimiter) else { return nil }
            self.user = user
            self.password = password
        }

        fileprivate static func isCommandDelimiter(_ byte: UInt8) -> Bool {
            byte == 0 || byte == 10 || byte == 13
        }
    }

    private enum Scheme: String {
        case ftp, ftps, ftpes
    }

    private let scheme: Scheme
    private let authority: String
    private let components: [String]
    public let credentials: Credentials?

    public static func matches(_ input: String) -> Bool {
        guard let separator = input.range(of: "://") else { return false }
        return Scheme(rawValue: input[..<separator.lowerBound].lowercased()) != nil
    }

    public init?(_ input: String) {
        let normalized = input.replacingOccurrences(of: "\\", with: "/")
        guard Self.matches(normalized), let parsed = URLComponents(string: normalized),
              let scheme = parsed.scheme.flatMap({ Scheme(rawValue: $0.lowercased()) }),
              let host = parsed.encodedHost?.lowercased(), !host.isEmpty,
              let decodedHost = parsed.host, decodedHost.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              decodedHost.rangeOfCharacter(from: CharacterSet(charactersIn: "/\\@?#")) == nil,
              !decodedHost.utf8.contains(where: Credentials.isCommandDelimiter),
              parsed.query == nil, parsed.fragment == nil else { return nil }

        let authority = normalized.dropFirst(scheme.rawValue.count + 3).prefix { $0 != "/" }
        guard authority.last != ":", parsed.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        var components: [String] = []
        for encoded in parsed.percentEncodedPath.split(separator: "/") {
            guard let component = String(encoded).removingPercentEncoding, !component.contains("/"),
                  !component.utf8.contains(where: Credentials.isCommandDelimiter) else { return nil }
            if component == ".." { _ = components.popLast() }
            else if component != "." { components.append(component) }
        }

        var credentials: Credentials?
        if parsed.percentEncodedUser != nil || parsed.percentEncodedPassword != nil {
            guard let user = parsed.user,
                  let value = Credentials(user: user, password: parsed.password ?? "") else { return nil }
            credentials = value
        }

        self.scheme = scheme
        self.authority = host + (parsed.port.map { ":\($0)" } ?? "")
        self.components = components
        self.credentials = credentials
    }

    private init(scheme: Scheme, authority: String, components: [String]) {
        self.scheme = scheme
        self.authority = authority
        self.components = components
        credentials = nil
    }

    public var endpoint: String { "\(scheme.rawValue)://\(authority)" }
    public var path: String { endpoint + "/" + encodedPath }
    public var name: String { components.last ?? authority }
    public var parent: Self? {
        components.isEmpty ? nil : Self(scheme: scheme, authority: authority, components: Array(components.dropLast()))
    }

    public func child(named name: String) -> Self? {
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"),
              !name.utf8.contains(where: Credentials.isCommandDelimiter) else { return nil }
        return Self(scheme: scheme, authority: authority, components: components + [name])
    }

    var requiresTLS: Bool { scheme != .ftp }
    var transferURL: String {
        // libcurl uses a leading encoded slash for paths relative to the server root.
        let transport = scheme == .ftpes ? Scheme.ftp : scheme
        return "\(transport.rawValue)://\(authority)/%2F" + (components.isEmpty ? "" : encodedPath + "/")
    }

    private var encodedPath: String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return components.map { $0.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "/")
    }
}
