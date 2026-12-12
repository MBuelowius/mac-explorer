// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol BitmapHelper: AnyObject {
    func rotateAsync(_ path: String, degrees: Int) async throws
}
