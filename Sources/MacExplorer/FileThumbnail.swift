import AppKit
import ExplorerCore
import QuickLookThumbnailing

@MainActor
final class FileThumbnail: NSImageView {
    private var request: QLThumbnailGenerator.Request?
    private var generation = UUID()
    private var entry: FileEntry?
    private var requestedSize: CGFloat = 48

    func display(_ entry: FileEntry, size: CGFloat) {
        cancel()
        self.entry = entry
        requestedSize = size
        image = NSWorkspace.shared.icon(forFile: entry.url.path)
        imageScaling = .scaleProportionallyUpOrDown
        guard !entry.isDirectory, !entry.isPlaceholder else { return }
        let token = generation
        let request = QLThumbnailGenerator.Request(fileAt: entry.url, size: NSSize(width: size, height: size),
                                                  scale: window?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        self.request = request
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] representation, _ in
            let cgImage = representation?.cgImage
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                self.request = nil
                if let cgImage { self.image = NSImage(cgImage: cgImage, size: .zero) }
            }
        }
    }

    func cancel() {
        generation = UUID()
        if let request { QLThumbnailGenerator.shared.cancel(request) }
        request = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancel() }
        else if let entry, request == nil { display(entry, size: requestedSize) }
    }
}
