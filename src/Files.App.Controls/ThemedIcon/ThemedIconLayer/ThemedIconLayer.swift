// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public struct ThemedIconLayer: Decodable, Sendable {
    public let pathData: String
    public let layerType: ThemedIconLayerType
    public let layerSize: CGFloat
    public let opacity: Float

    public init(pathData: String, layerType: ThemedIconLayerType = .base, layerSize: CGFloat = 16, opacity: Float = 1) {
        self.pathData = pathData
        self.layerType = layerType
        self.layerSize = layerSize
        self.opacity = opacity
    }
}
