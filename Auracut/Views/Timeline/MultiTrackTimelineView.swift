import SwiftUI

/// Multi-track Non-Linear Timeline with:
/// - Frame-accurate playhead scrubbing
/// - Pinch-to-zoom time scaling with haptic ticks
/// - All 5 track layers (Primary Video, Overlay/PIP, Audio, Text & Stickers, Adjustment Layers)
public struct MultiTrackTimelineView: View {
    @EnvironmentObject private var appState: AppState
    @State private var baseZoom: CGFloat?

    private let leadingInset: CGFloat = 18

    public init() {}

    public var body: some View {
        GeometryReader { geo in
            let project = appState.activeProject
            let totalDuration = max(10.0, (project?.duration ?? 0.0) + 6.0)
            let pps = appState.timelineZoom
            let contentWidth = max(geo.size.width, leadingInset * 2 + CGFloat(totalDuration) * pps)
            let playheadX = leadingInset + CGFloat(appState.currentTime) * pps

            ZStack(alignment: .topLeading) {
                AuracutTheme.background

                ScrollView([.horizontal, .vertical], showsIndicators: false) {
                    ZStack(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 8) {
                            // Time Ruler (drag to scrub)
                            timeRuler(duration: totalDuration, pps: pps, width: contentWidth)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 0)
                                        .onChanged { value in
                                            let sec = Double((value.location.x - leadingInset) / max(1, pps))
                                            appState.pause()
                                            appState.scrub(to: sec)
                                        }
                                )

                            if let project {
                                ForEach(project.tracks) { track in
                                    trackRow(for: track, projectId: project.id, pps: pps, contentWidth: contentWidth)
                                }
                            }
                        }
                        .padding(.bottom, 24)

                        // Playhead needle across all tracks
                        PlayheadView(
                            xPosition: playheadX,
                            height: max(geo.size.height, 260)
                        )
                    }
                    .frame(width: contentWidth, alignment: .topLeading)
                }
                .simultaneousGesture(pinchToZoomGesture)
            }
        }
    }

    private func timeRuler(duration: Double, pps: CGFloat, width: CGFloat) -> some View {
        let stepSeconds: Double = pps >= 110 ? 0.5 : (pps >= 50 ? 1.0 : 2.0)

        return Canvas { context, size in
            var t = 0.0
            while t <= duration {
                let x = leadingInset + CGFloat(t) * pps
                let isMajor = abs(t.truncatingRemainder(dividingBy: stepSeconds * 2)) < 0.01
                let tickHeight: CGFloat = isMajor ? 10 : 5
                var path = Path()
                path.move(to: CGPoint(x: x, y: size.height - tickHeight))
                path.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(path, with: .color(AuracutTheme.textMuted), lineWidth: 1)

                if isMajor {
                    let label = String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60)
                    context.draw(
                        Text(label)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(AuracutTheme.textSecondary),
                        at: CGPoint(x: x + 14, y: 7)
                    )
                }
                t += stepSeconds
            }
        }
        .frame(width: width, height: 22)
        .background(AuracutTheme.surface.opacity(0.6))
    }

    @ViewBuilder
    private func trackRow(for track: Track, projectId: UUID, pps: CGFloat, contentWidth: CGFloat) -> some View {
        switch track.kind {
        case .primaryVideo, .overlay:
            VideoTrackRow(track: track, projectId: projectId, pixelsPerSecond: pps, leadingInset: leadingInset)
                .frame(width: contentWidth, alignment: .leading)

        case .audio:
            ZStack(alignment: .leading) {
                ForEach(track.clips) { clip in
                    let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                    let w = max(32, CGFloat(clip.timelineDuration) * pps)
                    AudioWaveformView(
                        clip: clip,
                        projectId: projectId,
                        width: w,
                        isSelected: appState.selectedClipID == clip.id
                    )
                    .offset(x: x)
                    .onTapGesture {
                        appState.selectClip(clip, in: track)
                    }
                }
            }
            .frame(width: contentWidth, height: track.clips.isEmpty ? 28 : 44, alignment: .leading)

        case .text:
            ZStack(alignment: .leading) {
                ForEach(track.clips) { clip in
                    let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                    let w = max(44, CGFloat(clip.timelineDuration) * pps)
                    let isSelected = appState.selectedClipID == clip.id
                    HStack(spacing: 4) {
                        Image(systemName: "textformat")
                            .font(.system(size: 10, weight: .bold))
                        Text(clip.textStyle?.text ?? clip.displayName)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(width: w, height: 30, alignment: .leading)
                    .background(Color(hex: 0x5B2C6F), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isSelected ? AuracutTheme.accentCyan : Color.white.opacity(0.2), lineWidth: isSelected ? 2 : 1)
                    )
                    .offset(x: x)
                    .onTapGesture {
                        appState.selectClip(clip, in: track)
                        appState.activeSheet = .textEditor
                    }
                }
            }
            .frame(width: contentWidth, height: track.clips.isEmpty ? 26 : 34, alignment: .leading)

        case .adjustment:
            ZStack(alignment: .leading) {
                ForEach(track.clips) { clip in
                    let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                    let w = max(44, CGFloat(clip.timelineDuration) * pps)
                    let isSelected = appState.selectedClipID == clip.id
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10, weight: .bold))
                        Text(clip.displayName)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .frame(width: w, height: 28, alignment: .leading)
                    .background(Color(hex: 0x3A3A1E), in: RoundedRectangle(cornerRadius: 6))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(isSelected ? AuracutTheme.accentCyan : Color.yellow.opacity(0.4), lineWidth: isSelected ? 2 : 1)
                    )
                    .offset(x: x)
                    .onTapGesture {
                        appState.selectClip(clip, in: track)
                        appState.activeSheet = .colorGrading
                    }
                }
            }
            .frame(width: contentWidth, height: track.clips.isEmpty ? 22 : 32, alignment: .leading)
        }
    }

    private var pinchToZoomGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                if baseZoom == nil { baseZoom = appState.timelineZoom }
                let next = min(max((baseZoom ?? 64.0) * scale, 16.0), 220.0)
                if abs(next - appState.timelineZoom) > 12 {
                    HapticManager.shared.snapTick()
                }
                appState.timelineZoom = next
            }
            .onEnded { _ in
                baseZoom = nil
            }
    }
}
