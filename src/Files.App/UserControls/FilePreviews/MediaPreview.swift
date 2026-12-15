// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import AVKit

// macOS: MediaPlayerElement with compact transport controls -> AVPlayerView with inline controls. Upstream's Alt+Space
// accelerator inside the control is Space in AVPlayerView once it has focus; Ctrl+Space still toggles from the file list.
final class MediaPreview: NSView {
    private let userSettingsService = Ioc.default.getRequiredService(IInfoPaneSettingsService.self)
    let viewModel: MediaPreviewViewModel
    private let playerContext = AVPlayerView()
    private var volumeChanged: NSKeyValueObservation?

    init(_ viewModel: MediaPreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let player = AVPlayer(playerItem: viewModel.source)
        player.volume = Float(userSettingsService.mediaVolume)
        playerContext.player = player
        playerContext.controlsStyle = .inline
        fill(with: playerContext)
        volumeChanged = player.observe(\.volume) { [weak self] player, _ in
            Task { @MainActor in self?.mediaPlayerVolumeChanged(player) }
        }
        viewModel.togglePlaybackRequested = { [weak self] in self?.togglePlaybackRequestInvoked() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func mediaPlayerVolumeChanged(_ player: AVPlayer) {
        if Double(player.volume) != userSettingsService.mediaVolume { userSettingsService.mediaVolume = Double(player.volume) }
    }

    private func togglePlaybackRequestInvoked() {
        guard let player = playerContext.player else { return }
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    // The player keeps playing after its view is gone unless it is stopped, so the pane calls this when it swaps content.
    func unloadPreview() {
        volumeChanged = nil
        playerContext.player?.pause()
        playerContext.player?.replaceCurrentItem(with: nil)
        playerContext.player = nil
        viewModel.togglePlaybackRequested = nil
        viewModel.previewControlBaseUnloaded()
    }
}
