import SwiftUI

/// Direct-manipulation canvas overlay supporting pinch-to-scale, two-finger rotation,
/// and drag-to-reposition on the preview canvas with center snap guides and haptics.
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
            // Center alignment snap guidelines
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

            if let clip = appState.selectedClip,
               clip.type != .audio && clip.type != .adjustment {
                let eval = clip.evaluatedTransform(at: appState.currentTime)
                let boxW = max(60, canvasSize.width * 0.65 * CGFloat(eval.scale))
                let boxH = max(44, canvasSize.height * 0.45 * CGFloat(eval.scale))
                let offsetX = CGFloat(eval.positionX) * canvasSize.width * 0.5
                let offsetY = CGFloat(eval.positionY) * canvasSize.height * 0.5

                RoundedRectangle(cornerRadius: 4)
                    .stroke(AuracutTheme.accentCyan, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: min(boxW, canvasSize.width * 1.3), height: min(boxH, canvasSize.height * 1.3))
                    .rotationEffect(.degrees(eval.rotation))
                    .offset(x: offsetX, y: offsetY)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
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

                // Magnetic snap to canvas center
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

                appState.mutateSelectedClip(recordUndo: false, rebuildComposition: true) { target in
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
                appState.mutateSelectedClip(recordUndo: false, rebuildComposition: true) { target in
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
                // Snap to 0/90/180 degrees
                for cardinal in [-180.0, -90.0, 0.0, 90.0, 180.0] where abs(next - cardinal) < 4.0 {
                    next = cardinal
                }
                appState.mutateSelectedClip(recordUndo: false, rebuildComposition: true) { target in
                    target.transform.rotation = next
                }
            }
            .onEnded { _ in
                initialRotation = nil
            }
    }
}
