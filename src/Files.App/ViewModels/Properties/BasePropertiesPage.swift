// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: a WinUI Page navigated to with a PropertiesPageNavigationParameter -> an NSView built from the parameter.
@MainActor
class BasePropertiesPage: NSView {
    let parameter: PropertiesPageNavigationParameter
    var appInstance: any IShellPage { parameter.appInstance }
    private(set) var baseProperties: BaseProperties?
    let viewModel = SelectedItemsPropertiesViewModel()
    // Set by MainPropertiesPage, so a page can open a sub page as upstream's Frame.Navigate does.
    var navigate: ((BasePropertiesPage) -> Void)?
    private var loadTask: Task<Void, Never>?

    init(_ parameter: PropertiesPageNavigationParameter) {
        self.parameter = parameter
        super.init(frame: .zero)
        switch parameter.parameter {
        case let drive as DriveItem:
            baseProperties = DriveProperties(viewModel: viewModel, driveItem: drive, instance: appInstance)
            // macOS: Storage Sense and the Windows format dialog -> System Settings' Storage pane and Disk Utility.
            viewModel.cleanupVisibility = !drive.isNetwork
            viewModel.formatVisibility = !drive.isNetwork && drive.id != "/"
        case let items as [ListedItem]:
            baseProperties = items.allSatisfy({ !$0.isFolder || $0.isArchive })
                ? CombinedFileProperties(viewModel: viewModel, listedItems: items, instance: appInstance)
                : CombinedProperties(viewModel: viewModel, listedItems: items, instance: appInstance)
        case let item as ListedItem:
            baseProperties = !item.isFolder || item.isArchive
                ? FileProperties(viewModel: viewModel, item: item, instance: appInstance)
                : FolderProperties(viewModel: viewModel, item: item, instance: appInstance)
        default:
            break
        }
        // macOS: EditAlbumCoverCommand and RemoveAlbumCoverCommand are not ported: macOS has no API that rewrites
        // embedded artwork (#22).
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, loadTask == nil else { return }
        loadTask = Task { [weak self] in await self?.loadPropertiesAsync() }
    }

    func loadPropertiesAsync() async {
        await baseProperties?.getSpecialPropertiesAsync()
    }

    func saveChangesAsync() async -> Bool { true }

    func dispose() {
        loadTask?.cancel()
    }
}
