// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class ColumnsLayoutPage: BaseLayoutPage {
    private struct Column {
        let path: String
        let shell: ColumnShellPage
        let page: ColumnLayoutPage
        let blade: BladeItem
        let changes: AnyCancellable
    }

    private let bladeView = BladeView(frame: .zero)
    private var columns: [Column] = []
    private var openingColumn = false

    override init(_ arguments: BaseShellPage.NavigationArguments) {
        super.init(arguments)
        scrollView.hasHorizontalScroller = true
        scrollView.hasVerticalScroller = false
        // macOS: WinUI column host ScrollViewer -> a horizontal clip view with independently scrolling tables.
        scrollView.documentView = bladeView
        bladeView.translatesAutoresizingMaskIntoConstraints = false
        let clip = scrollView.contentView
        NSLayoutConstraint.activate([
            bladeView.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            bladeView.topAnchor.constraint(equalTo: clip.topAnchor),
            bladeView.heightAnchor.constraint(equalTo: clip.heightAnchor)
        ])
        navigate(to: arguments.navPathParam)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for column in columns { column.shell.owner = associatedInstance?.owner }
        revealLastColumn()
    }

    func navigate(to path: String) {
        guard let parent = associatedInstance else { return }
        let paths = pathChain(for: path)
        let common = zip(columns, paths).prefix(while: { $0.path == $1 }).count
        let active = parent.owner?.activePaneOrColumn
        let currentResponder = window?.firstResponder as? NSView
        let activeHadFocus = (active as? NSView).map { currentResponder?.isDescendant(of: $0) == true } == true
        let activeRemoved = columns.dropFirst(common).contains { $0.shell === active }
        for column in columns.dropFirst(common) {
            bladeView.removeArrangedSubview(column.blade)
            column.blade.removeFromSuperview()
        }
        columns.removeLast(columns.count - common)
        for path in paths.dropFirst(common) {
            let shell = ColumnShellPage(path: path, parentShellPageInstance: parent)
            guard let page = shell.itemDisplayFrame.subviews.first as? ColumnLayoutPage else { continue }
            page.columnsOwner = self
            let blade = BladeItem(content: shell)
            blade.preferredWidth = { [weak page] in page?.preferredColumnWidth ?? 200 }
            let changes = shell.shellViewModel.propertyChanged.sink { [weak blade, weak shell] key in
                guard let shell else { return }
                if key == "isLoading", !shell.shellViewModel.isLoading, shell.hasItem { blade?.fitWidth() }
                if shell.isCurrentPane { (shell.parentShellPageInstance as? ModernShellPage)?.updateStatusBar() }
            }
            columns.append(Column(path: path, shell: shell, page: page, blade: blade, changes: changes))
            bladeView.addArrangedSubview(blade)
            if shell.hasItem { blade.fitWidth() }
        }
        for index in columns.indices {
            let nextIndex = index + 1
            let next = columns.indices.contains(nextIndex) ? columns[nextIndex].path : nil
            let column = columns[index]
            column.page.openedFolder = next
            if let next, !openingColumn || column.shell.selectedItems.isEmpty {
                Task { [weak shell = column.shell] in await shell?.selectItem(next) }
            }
        }
        revealLastColumn()
        if activeRemoved || (!openingColumn && parent.isCurrentPane) {
            if let last = columns.last {
                parent.owner?.activate(last.shell)
                if activeHadFocus { last.page.focusItems() }
            } else {
                parent.owner?.activate(parent)
            }
        }
    }

    func open(_ item: ListedItem, from source: ColumnLayoutPage, focus: Bool) {
        let destination = (item as? any IShortcutItem)?.targetPath ?? item.itemPath
        guard let path = destination, let parent = associatedInstance else { return }
        openingColumn = true
        parent.navigateToPath(path)
        openingColumn = false
        if focus, let page = columns.first(where: { $0.path == path })?.page, page !== source { page.focusItems() }
    }

    func closeColumns(after source: ColumnLayoutPage) {
        guard source.openedFolder != nil, let path = source.associatedInstance?.workingDirectory,
              let parent = associatedInstance else { return }
        openingColumn = true
        parent.navigateToPath(path)
        openingColumn = false
    }

    func selectItem(_ path: String) async {
        let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
        if let column = columns.first(where: { $0.path == parent }) ?? columns.last {
            await column.shell.selectItem(path)
        }
    }

    func focusPreviousColumn(from source: ColumnLayoutPage) {
        if let index = columns.firstIndex(where: { $0.page === source }), index > 0 {
            columns[index - 1].page.focusItems()
        }
    }

    override func focusItems() {
        let active = associatedInstance?.owner?.activePaneOrColumn
        (columns.first(where: { $0.shell === active }) ?? columns.last)?.page.focusItems()
    }

    override func startRename() {
        let active = associatedInstance?.owner?.activePaneOrColumn
        columns.first(where: { $0.shell === active })?.page.startRename()
    }

    private func revealLastColumn() {
        let clip = scrollView.contentView
        scrollView.layoutSubtreeIfNeeded()
        clip.scroll(to: NSPoint(x: max(0, bladeView.bounds.width - clip.bounds.width), y: 0))
        scrollView.reflectScrolledClipView(clip)
    }

    private func pathChain(for path: String) -> [String] {
        guard path.hasPrefix("/") else { return [path] }
        let persisted = Set(Ioc.default.getRequiredService(IQuickAccessService.self).pinnedFolders)
        let existingRoot = columns.first?.path
        var url = URL(fileURLWithPath: path, isDirectory: true)
        var paths = [url.path]
        while !persisted.contains(url.path), url.path != existingRoot, let parent = url.navigationParent {
            url = parent
            paths.append(url.path)
        }
        return paths.reversed()
    }
}
