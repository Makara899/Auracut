import SwiftUI
import AVFoundation
import MetalKit

/// High-performance `AVPlayerLayer` host view backed by our custom Metal `AuracutVideoCompositor`.
/// Dynamically fills the preview stage cleanly at the project's aspect ratio (never too small or clipped).
public struct VideoPreviewCanvas: View {
    @EnvironmentObject private var appState: AppState
    public let onTapEmptyImport: () -> Void

    public init(onTapEmptyImport: @escaping () -> Void = {}) {
        self.onTapEmptyImport = onTapEmptyImport
    }

    public var body: some View {
        GeometryReader { geo in
            let aspect = appState.activeProject?.aspectRatio.ratio ?? (9.0 / 16.0)
            let paddedSize = CGSize(
                width: max(40, geo.size.width - 16),
                height: max(40, geo.size.height - 10)
            )
            let fittedSize = fitSize(aspect: aspect, in: paddedSize)

            ZStack {
                AuracutTheme.background

                ZStack {
                    PlayerSurfaceView(player: appState.player)
                        .frame(width: fittedSize.width, height: fittedSize.height)
                        .background(Color.black)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(AuracutTheme.border, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 4)

                    if let project = appState.activeProject,
                       project.tracks.allSatisfy({ $0.clips.isEmpty }) {
                        Button(action: onTapEmptyImport) {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(AuracutTheme.accentCyan.opacity(0.18))
                                        .frame(width: 64, height: 64)
                                    Image(systemName: "plus")
                                        .font(.system(size: 26, weight: .bold))
                                        .foregroundStyle(AuracutTheme.accentCyan)
                                }
                                Text("Tap to Add Videos & Photos")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Select up to 20 clips at once")
                                    .font(.caption)
                                    .foregroundStyle(AuracutTheme.textSecondary)
                            }
                            .padding(24)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                        }
                        .buttonStyle(.plain)
                    }

                    // Freeform direct manipulation gesture layer for selected clips
                    GestureOverlayView(canvasSize: fittedSize)
                        .frame(width: fittedSize.width, height: fittedSize.height)

                    // Before / After Original indicator badge
                    if appState.isComparingOriginal {
                        VStack {
                            Text("ORIGINAL (NO FX)")
                                .font(.system(size: 10, weight: .heavy, design: .rounded))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(AuracutTheme.beatYellow, in: Capsule())
                                .padding(.top, 10)
                            Spacer()
                        }
                        .frame(width: fittedSize.width, height: fittedSize.height)
                        .allowsHitTesting(false)
                    }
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
