// Copyright (c) Files Community
// Licensed under the MIT License.

struct FileSystemStatusCode: OptionSet, Sendable {
    let rawValue: Int

    static let success: Self = []
    static let generic = Self(rawValue: 1)
    static let unauthorized = Self(rawValue: 2)
    static let notFound = Self(rawValue: 4)
    static let inUse = Self(rawValue: 8)
    static let nameTooLong = Self(rawValue: 16)
    static let alreadyExists = Self(rawValue: 32)
    static let notAFolder = Self(rawValue: 64)
    static let notAFile = Self(rawValue: 128)
    static let readOnly = Self(rawValue: 256)
    static let propertyLoss = Self(rawValue: 512)
    static let inProgress = Self(rawValue: 1024)
    static let fileTooLarge = Self(rawValue: 2048)
}
