// Licensed under the MIT License.

import ActivityKit
import Foundation

public struct FileOperationActivityState: Codable, Hashable, Sendable {
    public let count: Int
    public let percent: Int?

    public init(count: Int, percent: Int?) {
        self.count = count
        self.percent = percent
    }

    public static let statusCenterURL = URL(string: "refiles://status-center")!
}

@available(macOS 27.3, *)
public struct FileOperationActivity: ActivityAttributes {
    public typealias ContentState = FileOperationActivityState

    public init() {}
}
