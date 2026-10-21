import Foundation

public struct TransferProgress: Codable, Sendable {
    public var completedBytes: Int64
    public var totalBytes: Int64?
    public var currentPath: String?
    public var phase: String
    public var bytesPerSecond: Double?

    public init(completedBytes: Int64, totalBytes: Int64? = nil, currentPath: String? = nil,
                phase: String = "preparing", bytesPerSecond: Double? = nil) {
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
        self.currentPath = currentPath
        self.phase = phase
        self.bytesPerSecond = bytesPerSecond
    }

    public var fractionCompleted: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, Double(completedBytes) / Double(totalBytes)))
    }
}
