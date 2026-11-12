import AppKit
import Quartz

@MainActor
final class QuickLookPreviewContent {
    enum Availability: Equatable { case local, downloadRequired }

    let view: NSView
    private var closeAction: (() -> Void)?

    init(view: NSView, close: @escaping () -> Void) {
        self.view = view
        closeAction = close
    }

    func close() {
        let action = closeAction
        closeAction = nil
        action?()
        view.removeFromSuperview()
    }

    static func native(_ url: URL, in container: NSView, clearsItemOnClose: Bool = true) -> QuickLookPreviewContent? {
        guard let preview = QLPreviewView(frame: .zero, style: .normal) else { return nil }
        preview.autostarts = false
        preview.shouldCloseWithWindow = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(preview)
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            preview.topAnchor.constraint(equalTo: container.topAnchor),
            preview.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        preview.previewItem = url as NSURL
        return QuickLookPreviewContent(view: preview) {
            if clearsItemOnClose { preview.previewItem = nil }
            preview.close()
        }
    }

    static func availability(for url: URL) throws -> Availability {
        var fresh = url
        fresh.removeAllCachedResourceValues()
        let values = try fresh.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        return availability(isUbiquitous: values.isUbiquitousItem, status: values.ubiquitousItemDownloadingStatus)
    }

    static func availability(isUbiquitous: Bool?, status: URLUbiquitousItemDownloadingStatus?) -> Availability {
        isUbiquitous == true && status != .current ? .downloadRequired : .local
    }
}
