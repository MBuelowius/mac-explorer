// Copyright (c) Files Community
// Licensed under the MIT License.

protocol IThreadingService: Sendable {
    func executeOnUiThreadAsync<Result: Sendable>(_ action: @MainActor @Sendable () throws -> Result) async rethrows -> Result
}
