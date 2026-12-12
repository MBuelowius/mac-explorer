// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import os

public struct FileLoggerProvider {
    private let subsystem: String

    public init(subsystem: String = Bundle.main.bundleIdentifier ?? "MacExplorer") {
        self.subsystem = subsystem
    }

    // macOS: the shared log file provider -> loggers identified by subsystem and category.
    public func createLogger(_ categoryName: String) -> FileLogger {
        Logger(subsystem: subsystem, category: categoryName)
    }
}
