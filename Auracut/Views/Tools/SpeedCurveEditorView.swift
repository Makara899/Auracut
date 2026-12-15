import SwiftUI

public struct SpeedCurveEditorView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var mode: Int = 0 // 0 = Normal, 1 = Curve

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                if let clip = appState.selectedClip {
                    ScrollView {
                        VStack(spacing: 20) {
                            Picker("Speed Mode", selection: $mode) {
                                Text("Normal").tag(0)
                                Text("Curve").tag(1)
                            }
                            .pickerStyle(.segmented)

                            if mode == 0 {
                                constantSpeedSection(clip: clip)
                            } else {
                                speedCurveSection(clip: clip)
                            }

                            VStack(spacing: 14) {
                                Toggle("Preserve Pitch", isOn: Binding(
                                    get: { clip.preservePitch },
                                    set: { val in appState.mutateSelectedClip { $0.preservePitch = val } }
                                ))
                                .tint(AuracutTheme.accentCyan)

                                HStack {
                                    Text("Smooth Slow-Mo")
                                        .font(.subheadline)
                                        .foregroundStyle(AuracutTheme.textPrimary)
                                    Spacer()
                                    Picker("Blending", selection: Binding(
                                        get: { clip.frameBlending },
                                        set: { val in appState.mutateSelectedClip { $0.frameBlending = val } }
                                    )) {
                                        ForEach(FrameBlendingMode.allCases) { m in
                                            Text(m.rawValue).tag(m)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                }
                            }
                            .padding(14)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .padding(16)
                    }
                } else {
                    Text("Select a video or audio clip first.")
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
            }
            .navigationTitle("Speed & Curve")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func constantSpeedSection(clip: Clip) -> some View {
        VStack(spacing: 12) {
            HStack {
                Text("Playback Speed")
                    .font(.subheadline.bold())
                Spacer()
                Text(String(format: "%.2fx", clip.speed))
                    .font(.system(size: 16, weight: .bold, design: .monospaced))
                    .foregroundStyle(AuracutTheme.accentCyan)
            }

            // Logarithmic-feeling slider covering 0.1x to 100x
            Slider(
                value: Binding(
                    get: { log10(max(0.1, clip.speed)) },
                    set: { logVal in
                        let speedVal = pow(10.0, logVal)
                        appState.mutateSelectedClip(recordUndo: false) {
                            $0.speedCurvePreset = .none
                            $0.speed = min(max(speedVal, 0.1), 100.0)
                        }
                    }
                ),
                in: -1.0...2.0
            )
            .tint(AuracutTheme.accentCyan)

            HStack(spacing: 8) {
                ForEach([0.25, 0.5, 1.0, 2.0, 5.0, 20.0], id: \.self) { preset in
                    Button("\(preset, specifier: preset < 1 ? "%.2gx" : "%.0fx")") {
                        appState.mutateSelectedClip {
                            $0.speedCurvePreset = .none
                            $0.speed = preset
                        }
                        HapticManager.shared.snapTick()
                    }
                    .font(.caption.bold())
                    .foregroundStyle(abs(clip.speed - preset) < 0.05 ? .black : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        abs(clip.speed - preset) < 0.05 ? AuracutTheme.accentCyan : AuracutTheme.surfaceElevated,
                        in: Capsule()
                    )
                }
            }
        }
        .padding(16)
        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func speedCurveSection(clip: Clip) -> some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(SpeedCurvePreset.allCases) { preset in
                        Button(preset.rawValue) {
                            appState.mutateSelectedClip {
                                $0.speedCurvePreset = preset
                                $0.speedCurvePoints = preset.controlPoints
                            }
                            HapticManager.shared.selectionChanged()
                        }
                        .font(.caption.bold())
                        .foregroundStyle(clip.speedCurvePreset == preset ? .black : .white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            clip.speedCurvePreset == preset ? AuracutTheme.accentCyan : AuracutTheme.surfaceElevated,
                            in: Capsule()
                        )
                    }
                }
            }

            // Interactive Bezier Speed Graph
            InteractiveSpeedCurveCanvas(points: clip.speedCurvePoints) { updatedIndex, newSpeed in
                appState.mutateSelectedClip(recordUndo: false) { target in
                    target.speedCurvePreset = .custom
                    if target.speedCurvePoints.indices.contains(updatedIndex) {
                        target.speedCurvePoints[updatedIndex].speed = newSpeed
                    }
                }
            }
            .frame(height: 170)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

private struct InteractiveSpeedCurveCanvas: View {
    let points: [SpeedControlPoint]
    let onDragPoint: (Int, Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let sorted = points.sorted { $0.position < $1.position }

            ZStack {
                // Horizontal 1.0x reference line
                Path { p in
                    let y1x = yForSpeed(1.0, height: h)
                    p.move(to: CGPoint(x: 12, y: y1x))
                    p.addLine(to: CGPoint(x: w - 12, y: y1x))
                }
                .stroke(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                // Smooth Bezier curve connecting speed control points
                Path { path in
                    guard sorted.count >= 2 else { return }
                    let coords = sorted.map {
                        CGPoint(x: 16 + CGFloat($0.position) * (w - 32), y: yForSpeed($0.speed, height: h))
                    }
                    path.move(to: coords[0])
                    for i in 0..<(coords.count - 1) {
                        let p0 = coords[i]
                        let p1 = coords[i + 1]
                        let midX = (p0.x + p1.x) * 0.5
                        path.addCurve(
                            to: p1,
                            control1: CGPoint(x: midX, y: p0.y),
                            control2: CGPoint(x: midX, y: p1.y)
                        )
                    }
                }
                .stroke(AuracutTheme.accentCyan, lineWidth: 2.5)

                // Draggable handles
                ForEach(Array(points.enumerated()), id: \.element.id) { index, pt in
                    let x = 16 + CGFloat(pt.position) * (w - 32)
                    let y = yForSpeed(pt.speed, height: h)

                    Circle()
                        .fill(AuracutTheme.accentCyan)
                        .frame(width: 18, height: 18)
                        .overlay(Circle().stroke(.black, lineWidth: 2))
                        .position(x: x, y: y)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let nextSpeed = speedForY(value.location.y, height: h)
                                    onDragPoint(index, nextSpeed)
                                }
                        )
                }
            }
        }
        .padding(8)
    }

    private func yForSpeed(_ speed: Double, height: CGFloat) -> CGFloat {
        let clamped = min(max(speed, 0.1), 6.0)
        let norm = (clamped - 0.1) / 5.9
        return (height - 20) - CGFloat(norm) * (height - 40)
    }

    private func speedForY(_ y: CGFloat, height: CGFloat) -> Double {
        let clampedY = min(max(y, 20), height - 20)
        let norm = Double((height - 20 - clampedY) / max(1, height - 40))
        return min(max(0.1 + norm * 5.9, 0.1), 6.0)
    }
}
