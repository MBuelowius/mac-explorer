import AppKit
import ExplorerCore

@MainActor
final class TransferLiveActivity: NSObject {
    private let showActivity: () -> Void
    private let stop: () -> Void
    private var statusItem: NSStatusItem?
    private var dockView: TransferDockView?
    private var previousDockView: NSView?
    private let titleItem = NSMenuItem(title: "File transfer", action: nil, keyEquivalent: "")
    private let fileItem = NSMenuItem(title: "Preparing…", action: nil, keyEquivalent: "")
    private let bytesItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let speedItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let remainingItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let stopItem = NSMenuItem(title: "Stop", action: #selector(stopTransfer), keyEquivalent: "")

    init(showActivity: @escaping () -> Void, stop: @escaping () -> Void) {
        self.showActivity = showActivity
        self.stop = stop
        super.init()
    }

    isolated deinit {
        if let statusItem {
            statusItem.menu?.removeAllItems()
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        if let dockView, NSApp.dockTile.contentView === dockView {
            NSApp.dockTile.contentView = previousDockView
            NSApp.dockTile.display()
        }
    }

    func update(record: OperationRecord?, isOperating: Bool, isStopping: Bool) {
        guard isOperating else {
            if let statusItem {
                statusItem.menu?.removeAllItems()
                NSStatusBar.system.removeStatusItem(statusItem)
            }
            statusItem = nil
            if let dockView, NSApp.dockTile.contentView === dockView {
                dockView.progress.stopAnimation(nil)
                NSApp.dockTile.contentView = previousDockView
                NSApp.dockTile.display()
            }
            dockView = nil
            previousDockView = nil
            return
        }
        installIfNeeded()
        let progress = record?.transferProgress
        var title = isStopping ? "Stopping…" : (record?.title ?? "File transfer")
        if !isStopping, progress?.phase == "verifying" { title += " · Verifying" }
        titleItem.title = title
        let currentPath = progress?.currentPath
        fileItem.title = currentPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? progress?.phase ?? "Preparing…"
        fileItem.toolTip = currentPath
        bytesItem.isHidden = progress == nil
        if let progress {
            let completed = ByteCountFormatter.string(fromByteCount: max(0, progress.completedBytes), countStyle: .file)
            if let total = progress.totalBytes, total > 0 {
                bytesItem.title = "\(completed) of \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
            } else {
                bytesItem.title = "\(completed) transferred"
            }
        }
        speedItem.isHidden = true
        remainingItem.isHidden = true
        if !isStopping, let progress, progress.phase == "copying", let speed = progress.bytesPerSecond, speed.isFinite, speed > 0,
           speed < Double(Int64.max) {
            speedItem.title = "\(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file))/s"
            speedItem.isHidden = false
            if let total = progress.totalBytes, total > 0, progress.completedBytes >= 0,
               progress.completedBytes < total {
                let seconds = Double(total - progress.completedBytes) / speed
                if seconds.isFinite, seconds < Double(Int.max / 2) {
                    let minutes = Int(ceil(seconds / 60))
                    remainingItem.title = seconds < 60 ? "Less than a minute remaining" : "About \(minutes) min remaining"
                    remainingItem.isHidden = false
                }
            }
        }
        stopItem.title = isStopping ? "Stopping…" : "Stop"
        stopItem.isEnabled = !isStopping
        let description = [titleItem, fileItem, bytesItem, speedItem, remainingItem]
            .filter { !$0.isHidden }.map(\.title).joined(separator: ", ")
        statusItem?.button?.toolTip = description
        statusItem?.button?.setAccessibilityLabel("File transfer")
        statusItem?.button?.setAccessibilityValue(description)
        if let fraction = progress?.fractionCompleted, fraction.isFinite {
            dockView?.progress.stopAnimation(nil)
            dockView?.progress.isIndeterminate = false
            dockView?.progress.doubleValue = min(1, max(0, fraction))
        } else {
            dockView?.progress.isIndeterminate = true
            dockView?.progress.startAnimation(nil)
        }
        dockView?.progress.setAccessibilityLabel(description)
        NSApp.dockTile.display()
    }

    private func installIfNeeded() {
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "File transfer")
            let menu = NSMenu()
            menu.autoenablesItems = false
            for row in [titleItem, fileItem, bytesItem, speedItem, remainingItem] {
                row.isEnabled = false
                menu.addItem(row)
            }
            menu.addItem(.separator())
            let show = NSMenuItem(title: "Show File Activity", action: #selector(openActivity), keyEquivalent: "")
            show.target = self
            menu.addItem(show)
            stopItem.target = self
            menu.addItem(stopItem)
            item.menu = menu
            statusItem = item
        }
        if dockView == nil {
            previousDockView = NSApp.dockTile.contentView
            let view = TransferDockView(icon: NSApp.applicationIconImage, size: NSApp.dockTile.size)
            dockView = view
            NSApp.dockTile.contentView = view
        }
    }

    @objc private func openActivity() { showActivity() }
    @objc private func stopTransfer() { stop() }
}

@MainActor
private final class TransferDockView: NSView {
    let progress = NSProgressIndicator()

    init(icon: NSImage, size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        let image = NSImageView(frame: bounds)
        image.image = icon
        image.imageScaling = .scaleProportionallyUpOrDown
        image.autoresizingMask = [.width, .height]
        addSubview(image)
        progress.style = .bar
        progress.minValue = 0
        progress.maxValue = 1
        progress.isDisplayedWhenStopped = true
        progress.frame = NSRect(x: size.width * 0.12, y: size.height * 0.09,
                                width: size.width * 0.76, height: 12)
        progress.autoresizingMask = [.width, .maxYMargin]
        addSubview(progress)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
