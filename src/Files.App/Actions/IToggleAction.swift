// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IToggleAction: IAction {
    var isOn: Bool { get }
}
