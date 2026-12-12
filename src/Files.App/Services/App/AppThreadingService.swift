// Copyright (c) Files Community
// Licensed under the MIT License.

struct ThreadingService: IThreadingService {
    // macOS: WinUI DispatcherQueue -> MainActor.run.
    func executeOnUiThreadAsync<Result: Sendable>(_ action: @MainActor @Sendable () throws -> Result) async rethrows -> Result {
        try await MainActor.run(body: action)
    }
}
