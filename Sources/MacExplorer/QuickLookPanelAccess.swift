import AppKit
import Quartz

@MainActor
protocol QuickLookPanel: AnyObject {
    var isVisible: Bool { get }
    var currentController: Any! { get }
    var dataSource: (any QLPreviewPanelDataSource)! { get set }
    var delegate: AnyObject! { get set }
    func reloadData()
    func makeKeyAndOrderFront(_ sender: Any?)
    func orderOut(_ sender: Any?)
}

extension QLPreviewPanel: QuickLookPanel {}

@MainActor
struct QuickLookPanelAccess {
    var create: @MainActor () -> (any QuickLookPanel)?
    var existing: @MainActor () -> (any QuickLookPanel)?

    static let native = QuickLookPanelAccess(
        create: { QLPreviewPanel.shared() },
        existing: {
            guard QLPreviewPanel.sharedPreviewPanelExists() else { return nil }
            return QLPreviewPanel.shared()
        })
}
