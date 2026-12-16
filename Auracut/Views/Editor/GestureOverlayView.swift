import SwiftUI

/// Clean direct-manipulation CapCut canvas overlay:
/// - ZERO ugly dashed box on main videos!
/// - Clean subtle solid frame ONLY on floating Text / Sticker / Overlay layers while paused & selected
/// - Smooth pinch-to-scale, rotate, and drag-to-reposition using zero-rebuild `mutateSelectedClipVisual`
/// - Double-tap Text directly on the preview to edit it!
public struct GestureOverlayView: View {
    @EnvironmentObject private var appState: AppState
    let canvasSize: CGSize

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
                    .fill(AuracutTheme.accentCyan.opacity(0.85))
                    .frame(width: 1, height: canvasSize.height)
            }
            if snappedCenterY {
                Rectangle()
                    .fill(AuracutTheme.accentCyan.opacity(0.85))
                    .frame(width: canvasSize.width, height: 1)
            }

            // Show selection frame ONLY on Text / Sticker clips while paused — NEVER on main video!
            if !appState.isPlaying,
               let clip = appState.selectedClip,
               (clip.type == .text || clip.type == .sticker) {
                let eval = clip.evaluatedTransform(at: appState.currentTime)
                let boxW = min(max(90, canvasSize.width * 0.56 * CGFloat(eval.scale)), canvasSize.width * 0.92)
                let boxH = min(max(46, canvasSize.height * 0.18 * CGFloat(eval.scale)), canvasSize.height * 0.6)
                let offsetX = CGFloat(eval.positionX) * canvasSize.width * 0.5
                let offsetY = CGFloat(eval.positionY) * canvasSize.height * 0.5

                ZStack {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                        .frame(width: boxW, height: boxH)

                    // Top-left Delete (✕) handle
                    Button {
                        appState.deleteSelectedClip()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(.black)
                            .frame(width: 22, height: 22)
                            .background(Color.white, in: Circle())
                            .shadow(radius: 2)
                    }
                    .offset(x: -boxW * 0.5, y: -boxH * 0.5)

                    // Top-right Duplicate handle
                    Button {
                        appState.duplicateSelectedClip()
                    } label: {
                        Image(systemName: "plus.square.on.square")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 22, height: 22)
                            .background(Color.white, in: Circle())
                            .shadow(radius: 2)
                    }
                    .offset(x: boxW * 0.5, y: -boxH * 0.5)
                }
                .rotationEffect(.degrees(eval.rotation))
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

    private var dragGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard let clip = appState.selectedClip,
                      clip.type != .audio && clip.type != .adjustment else { return }
                if dragStartPos == nil {
                    dragStartPos = CGPoint(x: clip.transform.positionX, y: clip.transform.positionY)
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

                appState.mutateSelectedClipVisual { target in
                    target.transform.positionX = min(max(nextX, -1.5), 1.5)
                    target.transform.positionY = min(max(nextY, -1.5), 1.5)
                }
            }
            .onEnded { _ in
                dragStartPos = nil
                snappedCenterX = false
                snappedCenterY = false
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { factor in
                guard let clip = appState.selectedClip,
                      clip.type != .audio && clip.type != .adjustment else { return }
                if initialScale == nil { initialScale = clip.transform.scale }
                let base = initialScale ?? 1.0
                let next = min(max(base * Double(factor), 0.1), 5.0)
                appState.mutateSelectedClipVisual { target in
                    target.transform.scale = next
                }
            }
            .onEnded { _ in
                initialScale = nil
            }
    }

    private var rotationGesture: some Gesture {
        RotationGesture()
            .onChanged { angle in
                guard let clip = appState.selectedClip,
                      clip.type != .audio && clip.type != .adjustment else { return }
                if initialRotation == nil { initialRotation = clip.transform.rotation }
                var next = (initialRotation ?? 0.0) + angle.degrees
                for cardinal in [-180.0, -90.0, 0.0, 90.0, 180.0] where abs(next - cardinal) < 4.0 {
                    next = cardinal
                }
                appState.mutateSelectedClipVisual { target in
                    target.transform.rotation = next
                }
            }
            .onEnded { _ in
                initialRotation = nil
            }
    }
}
