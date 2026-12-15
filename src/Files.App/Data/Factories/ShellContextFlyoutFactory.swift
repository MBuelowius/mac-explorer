// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

@MainActor
enum ShellContextFlyoutFactory {
    // macOS: the shell's "openas" handlers -> Launch Services applications that open every selected item, default first.
    static func getOpenWithItems(_ urls: [URL], other: NSMenuItem) -> NSMenu? {
        let workspace = NSWorkspace.shared
        // ponytail: one synchronous Launch Services query per selected item while the menu opens; group by content
        // type, or fill the submenu asynchronously like upstream, if large selections make it slow.
        let applications = openWithApplications(
            urls.map { workspace.urlsForApplications(toOpen: $0) },
            defaults: urls.map { workspace.urlForApplication(toOpen: $0) },
            identity: { Bundle(url: $0)?.bundleIdentifier ?? $0.path },
            name: { FileManager.default.displayName(atPath: $0.path) })
        guard applications.default != nil || !applications.others.isEmpty else { return nil }

        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ application: URL, suffix: String = "") {
            let item = OpenWithApplicationItem(title: FileManager.default.displayName(atPath: application.path) + suffix) {
                Task {
                    do { _ = try await workspace.open(urls, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration()) }
                    catch { _ = NSApp.presentError(error) }
                }
            }
            item.setVisibleImage(workspace.icon(forFile: application.path))
            item.image?.size = NSSize(width: 16, height: 16)
            menu.addItem(item)
        }
        if let application = applications.default {
            add(application, suffix: " (\("Default".getLocalizedResource()))")
            if !applications.others.isEmpty { menu.addItem(.separator()) }
        }
        for application in applications.others { add(application) }
        menu.addItem(.separator())
        menu.addItem(other)
        return menu
    }

    /// Applications that can open every item, each bundle once; the default only when all items share it.
    static func openWithApplications(_ candidates: [[URL]], defaults: [URL?], identity: (URL) -> String,
                                     name: (URL) -> String) -> (default: URL?, others: [URL]) {
        guard let first = candidates.first else { return (nil, []) }
        let rest = candidates.dropFirst().map { Set($0.map(identity)) }
        var seen = Set<String>()
        let common = first.filter { url in
            let id = identity(url)
            return seen.insert(id).inserted && rest.allSatisfy { $0.contains(id) }
        }
        let defaultIDs = Set(defaults.map { $0.map(identity) })
        let defaultApp = defaultIDs.count == 1 ? common.first { defaultIDs.contains(identity($0)) } : nil
        let others = common.filter { $0 != defaultApp }
            .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
        return (defaultApp, others)
    }
}

// macOS: NSMenuItem holds its target weakly, so the item targets itself to keep the action alive with the menu.
@MainActor
private final class OpenWithApplicationItem: NSMenuItem {
    private let perform: @MainActor () -> Void

    init(title: String, perform: @escaping @MainActor () -> Void) {
        self.perform = perform
        super.init(title: title, action: #selector(run(_:)), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc private func run(_ sender: Any?) { perform() }
}
