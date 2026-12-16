import SwiftUI

/// Silky 120fps direct-manipulation CapCut canvas overlay:
/// - ZERO ugly dashed box on main videos!
/// - Zero-lag live local `@State` dragging/scaling/rotating for Text & Stickers (commits cleanly on finger release—no AVPlayer seek stutter!)
/// - Tap any visible Text/Sticker directly on the preview to select it; double-tap Text to edit it immediately!
public struct GestureOverlayView: View {
    @EnvironmentObject private var appState: AppState
    let canvasSize: CGSize

    @State private var isInteracting: Bool = false
    @State private var livePosX: Double = 0
    @State private var livePosY: Double = 0
    @State private var liveScale: Double = 1
    @State private var liveRotation: Double = 0

    @State private var dragStartPos: CGPoint?
    @State private var initialScale: Double?
    @State private var initialRotation: Double?
    @State private var snappedCenterX: Bool = false
    @State private var snappedCenterY: Bool = false

    public init(canvasSize: CGSize) {
        self.canvasSize = canvasSize
    }

    public var body: some View {
        ZStack {
            // Center alignment snap guidelines (only visible while actively dragging)
            if snappedCenterX {
                Rectangle()
                    .fill(AuracutTheme.accentCyan.opacity(0.9))
                    .frame(width: 1.2, height: canvasSize.height)
            }
            if snappedCenterY {
                Rectangle()
                    .fill(AuracutTheme.accentCyan.opacity(0.9))
                    .frame(width: canvasSize.width, height: 1.2)
            }

            // Show selection frame & 120fps live drag preview ONLY on Text / Sticker clips — NEVER on main video!
            if !appState.isPlaying,
               let clip = appState.selectedClip,
               (clip.type == .text || clip.type == .sticker) {
                let eval = clip.evaluatedTransform(at: appState.currentTime)
                let curX = isInteracting ? livePosX : eval.positionX
                let curY = isInteracting ? livePosY : eval.positionY
                let curScale = isInteracting ? liveScale : eval.scale
                let curRot = isInteracting ? liveRotation : eval.rotation

                let offsetX = CGFloat(curX) * canvasSize.width * 0.5
                let offsetY = CGFloat(curY) * canvasSize.height * 0.5

                ZStack {
                    // Live crisp SwiftUI preview while dragging so it glides 1:1 under your finger at 120fps!
                    if clip.type == .text, let style = clip.textStyle {
                        let scaledPt = max(14, CGFloat(style.fontSize) * (canvasSize.width / 390.0))
                        Text(style.text)
                            .font(.custom(style.fontName, size: scaledPt))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(isInteracting ? Color(codable: style.textColor) : Color.clear)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(isInteracting && style.backgroundPillEnabled ? Color(codable: style.backgroundPillColor) : Color.clear)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                            )
                            .overlay(alignment: .topLeading) {
                                cornerDeleteButton
                                    .offset(x: -11, y: -11)
                            }
                            .overlay(alignment: .topTrailing) {
                                cornerDuplicateButton
                                    .offset(x: 11, y: -11)
                            }
                    } else if clip.type == .sticker, let symbol = clip.stickerSymbol {
                        Text(symbol)
                            .font(.system(size: max(36, canvasSize.width * 0.2)))
                            .opacity(isInteracting ? 0.95 : 0.001)
                            .padding(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.white.opacity(0.9), lineWidth: 1.5)
                            )
                            .overlay(alignment: .topLeading) {
                                cornerDeleteButton
                                    .offset(x: -11, y: -11)
                            }
                            .overlay(alignment: .topTrailing) {
                                cornerDuplicateButton
                                    .offset(x: 11, y: -11)
                            }
                    }
                }
                .scaleEffect(CGFloat(curScale))
                .rotationEffect(.degrees(curRot))
                .offset(x: offsetX, y: offsetY)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if let clip = appState.selectedClip, clip.type == .text {
                appState.activeSheet = .textEditor
            }
        }
        .gesture(dragGesture)
        .simultaneousGesture(magnificationGesture)
        .simultaneousGesture(rotationGesture)
    }

    private var cornerDeleteButton: some View {
        Button {
            appState.deleteSelectedClip()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .black))
                .foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .shadow(radius: 2)
        }
    }

    private var cornerDuplicateButton: some View {
        Button {
            appState.duplicateSelectedClip()
        } label: {
            Image(systemName: "plus.square.on.square")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.black)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .shadow(radius: 2)
        }
    }

    private func beginInteractionIfNeeded(clip: Clip) {
        if !isInteracting {
            let eval = clip.evaluatedTransform(at: appState.currentTime)
            livePosX = eval.positionX
            livePosY = eval.positionY
            liveScale = eval.scale
            liveRotation = eval.rotation
            isInteracting = true
        }
    }

    private func commitInteraction() {
        let finalX = livePosX
        let finalY = livePosY
        let finalScale = liveScale
        let finalRot = liveRotation
        isInteracting = false
        dragStartPos = nil
        initialScale = nil
        initialRotation = nil
        snappedCenterX = false
        snappedCenterY = false

        appState.mutateSelectedClipVisual { target in
            target.transform.positionX = finalX
            target.transform.positionY = finalY
            target.transform.scale = finalScale
            target.transform.rotation = finalRot
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard let clip = appState.selectedClip,
                      clip.type != .audio && clip.type != .adjustment else { return }
                beginInteractionIfNeeded(clip: clip)
                if dragStartPos == nil {
                    dragStartPos = CGPoint(x: livePosX, y: livePosY)
                }
                guard let start = dragStartPos, canvasSize.width > 1, canvasSize.height > 1 else { return }
                var nextX = Double(start.x) + Double(value.translation.width / (canvasSize.width * 0.5))
                var nextY = Double(start.y) + Double(value.translation.height / (canvasSize.height * 0.5))

                if abs(nextX) < 0.04 {
                    if !snappedCenterX { HapticManager.shared.snapTick() }
                    snappedCenterX = true
                    nextX = 0.0
                } else {
                    snappedCenterX = false
                }

                if abs(nextY) < 0.04 {
                    if !snappedCenterY { HapticManager.shared.snapTick() }
                    snappedCenterY = true
                    nextY = 0.0
                } else {
                    snappedCenterY = false
                }

                livePosX = min(max(nextX, -1.2), 1.2)
                livePosY = min(max(nextY, -1.2), 1.2)
            }
            .onEnded { _ in
                if isInteracting { commitInteraction() }
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { factor in
                guard let clip = appState.selectedClip,
                      clip.type != .audio && clip.type != .adjustment else { return }
                beginInteractionIfNeeded(clip: clip)
                if initialScale == nil { initialScale = liveScale }
                liveScale = min(max((initialScale ?? 1.0) * Double(factor), 0.2), 4.5)
            }
            .onEnded { _ in
                if isInteracting { commitInteraction() }
            }
    }

    private var rotationGesture: some Gesture {
        RotationGesture()
            .onChanged { angle in
                guard let clip = appState.selectedClip,
                      clip.type != .audio && clip.type != .adjustment else { return }
                beginInteractionIfNeeded(clip: clip)
                if initialRotation == nil { initialRotation = liveRotation }
                var next = (initialRotation ?? 0.0) + angle.degrees
                for cardinal in [-180.0, -90.0, 0.0, 90.0, 180.0] where abs(next - cardinal) < 4.0 {
                    next = cardinal
                }
                liveRotation = next
            }
            .onEnded { _ in
                if isInteracting { commitInteraction() }
            }
    }
}
