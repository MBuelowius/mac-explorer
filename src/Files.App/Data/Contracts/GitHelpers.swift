// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol GitHelpers: AnyObject {
    var isExecutingGitAction: Bool { get }
    var isExecutingGitActionChanged: PassthroughSubject<Void, Never> { get }
    func initializeRepositoryAsync(_ path: String) async throws
    func fetchOriginAsync(_ path: String, reportProgress: Bool) async throws
    func pullOriginAsync(_ path: String) async throws
    func pushToOriginAsync(_ path: String, branch: String?) async throws
    func syncOriginAsync(_ path: String, branch: String?) async throws
}
