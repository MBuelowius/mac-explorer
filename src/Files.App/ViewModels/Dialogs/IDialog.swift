// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IDialog: AnyObject {
    associatedtype ViewModel: AnyObject
    var viewModel: ViewModel { get }
    func showAsync() async -> DialogResult
    func hide()
}
