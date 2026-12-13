// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct AutoFitColumnsAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "AutoFitColumns".getLocalizedResource() }

    var description: String { "AutoFitColumnsDescription".getLocalizedResource() }

    var category: ActionCategory { .layout }

    var isExecutable: Bool {
        content.shellPage?.pageLayoutType == .details && content.hasItem
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(DetailsLayoutPageCommands.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let service = try ioc.getCommandService(DetailsLayoutPageCommands.self)
        try await service.autoFitColumns(page)
    }
}
