// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct CustomizeToolbarAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "CustomizeToolbar".getLocalizedResource() }

    var description: String { "CustomizeToolbarDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var isExecutable: Bool {
        window.canShowDialog
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(ToolbarCustomizationDialog.self) }

    func executeAsync(_ parameter: Any?) async throws {
        let service = try ioc.getCommandService(ToolbarCustomizationDialog.self)
        try await service.show(window.window)
    }
}
