import SwiftUI
import AppKit
import AVFoundation
import FlowZeroCore

final class PlayerLayerHostView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.clear.cgColor
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.clear.cgColor
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

struct AVPlayerLayerNSView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerHostView {
        let view = PlayerLayerHostView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerLayerHostView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }
}

@MainActor
final class SyncedVideoController: ObservableObject {
    @Published var isPlaying = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    var isScrubbing = false

    let beforePlayer = AVPlayer()
    let afterPlayer = AVPlayer()

    private var loadedBeforeURL: URL?
    private var loadedAfterURL: URL?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?

    init() {
        afterPlayer.isMuted = true
        let interval = CMTime(seconds: 0.05, preferredTimescale: 600)
        timeObserver = beforePlayer.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing else { return }
                let secs = time.seconds
                if secs.isFinite {
                    self.currentTime = max(0, secs)
                }
            }
        }
    }

    func load(beforeURL: URL, afterURL: URL?) {
        let beforeChanged = loadedBeforeURL != beforeURL
        let afterChanged = loadedAfterURL != afterURL

        if beforeChanged {
            pause()
            loadedBeforeURL = beforeURL
            currentTime = 0
            duration = 0

            let beforeItem = AVPlayerItem(url: beforeURL)
            beforePlayer.replaceCurrentItem(with: beforeItem)

            if let endObs = endObserver {
                NotificationCenter.default.removeObserver(endObs)
                endObserver = nil
            }
            endObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: beforeItem,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.isPlaying = false
                    self.beforePlayer.pause()
                    self.afterPlayer.pause()
                    if self.duration > 0 {
                        self.currentTime = self.duration
                    }
                }
            }

            Task {
                if let dur = try? await beforeItem.asset.load(.duration), dur.seconds.isFinite {
                    self.duration = max(0, dur.seconds)
                }
            }
        }

        if beforeChanged || afterChanged {
            loadedAfterURL = afterURL
            if let afterURL {
                let afterItem = AVPlayerItem(url: afterURL)
                afterPlayer.replaceCurrentItem(with: afterItem)
                afterPlayer.isMuted = true
                let syncTime = beforePlayer.currentTime()
                afterPlayer.seek(to: syncTime, toleranceBefore: .zero, toleranceAfter: .zero)
                if isPlaying {
                    afterPlayer.play()
                }
            } else {
                afterPlayer.replaceCurrentItem(with: nil)
            }
        }
    }

    func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            if duration > 0 && currentTime >= duration - 0.05 {
                seek(to: 0)
            } else if loadedAfterURL != nil {
                afterPlayer.seek(to: beforePlayer.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
            }
            beforePlayer.play()
            if loadedAfterURL != nil {
                afterPlayer.play()
            }
            isPlaying = true
        }
    }

    func pause() {
        beforePlayer.pause()
        afterPlayer.pause()
        isPlaying = false
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(duration > 0 ? duration : seconds, seconds))
        currentTime = clamped
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        beforePlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        if loadedAfterURL != nil {
            afterPlayer.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    func cleanup() {
        pause()
        if let obs = timeObserver {
            beforePlayer.removeTimeObserver(obs)
            timeObserver = nil
        }
        if let endObs = endObserver {
            NotificationCenter.default.removeObserver(endObs)
            endObserver = nil
        }
        beforePlayer.replaceCurrentItem(with: nil)
        afterPlayer.replaceCurrentItem(with: nil)
        loadedBeforeURL = nil
        loadedAfterURL = nil
    }
}

struct VideoBeforeAfterPreviewView: View {
    let beforeURL: URL
    let afterURL: URL?
    let metadata: MediaMetadata?
    @Binding var splitRatio: Double
    @Binding var zoomCorner: Bool

    @StateObject private var controller = SyncedVideoController()

    private var videoAspectRatio: CGFloat {
        guard let meta = metadata, meta.width > 0, meta.height > 0 else { return 16.0 / 9.0 }
        return CGFloat(meta.width) / CGFloat(meta.height)
    }

    var body: some View {
        VStack(spacing: 10) {
            GeometryReader { geo in
                let container = geo.size
                let fitted = fittedSize(in: container, aspect: videoAspectRatio)

                ZStack {
                    Color.black.opacity(0.25)

                    ZStack(alignment: .leading) {
                        AVPlayerLayerNSView(player: controller.beforePlayer)
                            .scaleEffect(zoomCorner ? 2.85 : 1.0, anchor: .bottomTrailing)
                            .frame(width: fitted.width, height: fitted.height)
                            .clipped()
                            .overlay(alignment: .topLeading) {
                                if afterURL != nil {
                                    labelPill("Trước")
                                }
                            }

                        if afterURL != nil {
                            AVPlayerLayerNSView(player: controller.afterPlayer)
                                .scaleEffect(zoomCorner ? 2.85 : 1.0, anchor: .bottomTrailing)
                                .frame(width: fitted.width, height: fitted.height)
                                .clipped()
                                .mask(
                                    HStack(spacing: 0) {
                                        Color.clear.frame(width: fitted.width * splitRatio)
                                        Color.black
                                    }
                                )
                                .overlay(alignment: .topTrailing) {
                                    labelPill("Sau (_clean)")
                                }

                            Rectangle()
                                .fill(Color.white.opacity(0.9))
                                .frame(width: 2, height: fitted.height)
                                .shadow(radius: 2)
                                .offset(x: fitted.width * splitRatio - 1)
                        }
                    }
                    .frame(width: fitted.width, height: fitted.height)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard afterURL != nil else { return }
                                splitRatio = min(1, max(0, value.location.x / max(1, fitted.width)))
                            }
                    )
                }
                .frame(width: container.width, height: container.height)
                .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            // Playback controls & timeline
            HStack(spacing: 10) {
                Button {
                    controller.togglePlayPause()
                } label: {
                    Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .keyboardShortcut(.space, modifiers: [])

                Text(formatTime(controller.currentTime))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .trailing)

                Slider(
                    value: Binding(
                        get: { controller.currentTime },
                        set: { newVal in
                            controller.seek(to: newVal)
                        }
                    ),
                    in: 0...max(0.01, controller.duration),
                    onEditingChanged: { editing in
                        controller.isScrubbing = editing
                    }
                )

                Text(formatTime(controller.duration))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 40, alignment: .leading)
            }

            if afterURL != nil {
                HStack {
                    Text("Kéo thanh trượt để so sánh Trước / Sau")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Slider(value: $splitRatio, in: 0...1)
                        .frame(width: 160)
                }
            }
        }
        .onAppear {
            controller.load(beforeURL: beforeURL, afterURL: afterURL)
        }
        .onChange(of: beforeURL) { _, newURL in
            controller.load(beforeURL: newURL, afterURL: afterURL)
        }
        .onChange(of: afterURL) { _, newAfter in
            controller.load(beforeURL: beforeURL, afterURL: newAfter)
        }
        .onDisappear {
            controller.cleanup()
        }
    }

    private func fittedSize(in container: CGSize, aspect: CGFloat) -> CGSize {
        guard container.width > 0, container.height > 0, aspect > 0 else { return container }
        let containerAspect = container.width / container.height
        if containerAspect > aspect {
            let h = container.height
            return CGSize(width: h * aspect, height: h)
        } else {
            let w = container.width
            return CGSize(width: w, height: w / aspect)
        }
    }

    private func labelPill(_ text: String) -> some View {
        Text(text)
            .font(.caption2.bold())
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(8)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds.rounded(.down))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
