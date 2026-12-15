import SwiftUI
import AVFoundation
import MetalKit

/// High-performance `AVPlayerLayer` host view backed by our custom Metal `AuracutVideoCompositor`.
/// Renders zero-copy 60fps/120fps frames while respecting the project's aspect ratio canvas.
public struct VideoPreviewCanvas: View {
    @EnvironmentObject private var appState: AppState

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let aspect = appState.activeProject?.aspectRatio.ratio ?? (9.0 / 16.0)
            let fittedSize = fitSize(aspect: aspect, in: geo.size)

            ZStack {
                AuracutTheme.background

                ZStack {
                    PlayerSurfaceView(player: appState.player)
                        .frame(width: fittedSize.width, height: fittedSize.height)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(AuracutTheme.border, lineWidth: 1)
                        )

                    if let project = appState.activeProject,
                       project.tracks.allSatisfy({ $0.clips.isEmpty }) {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.rectangle.on.folder")
                                .font(.system(size: 30))
                                .foregroundStyle(AuracutTheme.accentCyan)
                            Text("Import Video or Photo")
                                .font(.caption.bold())
                                .foregroundStyle(AuracutTheme.textSecondary)
                        }
                    }

                    // Freeform direct manipulation gesture layer for selected clips
                    GestureOverlayView(canvasSize: fittedSize)
                        .frame(width: fittedSize.width, height: fittedSize.height)
                }
                .position(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
            }
        }
    }

    private func fitSize(aspect: CGFloat, in container: CGSize) -> CGSize {
        guard container.width > 0, container.height > 0 else { return .zero }
        let containerAspect = container.width / container.height
        if containerAspect > aspect {
            let h = container.height
            return CGSize(width: h * aspect, height: h)
        } else {
            let w = container.width
            return CGSize(width: w, height: w / aspect)
        }
    }
}

private struct PlayerSurfaceView: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerContainerUIView {
        let view = PlayerContainerUIView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspect
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: PlayerContainerUIView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }
}

private final class PlayerContainerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
