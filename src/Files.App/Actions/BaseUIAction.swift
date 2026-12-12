// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol BaseUIAction: IAction {
    var ioc: Ioc { get }
}

extension BaseUIAction {
    var canShowDialog: Bool {
        ioc.getRequiredService(IWindowContext.self).canShowDialog
    }

    var isExecutable: Bool { canShowDialog }
}
