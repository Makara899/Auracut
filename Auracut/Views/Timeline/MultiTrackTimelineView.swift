import SwiftUI

/// Multi-track Non-Linear Timeline with:
/// - Frame-accurate playhead scrubbing
/// - Pinch-to-zoom time scaling with haptic ticks
/// - CapCut-style inline `+` Add Video/Photo and `+ Add audio / song` shortcuts
/// - Drag-to-reposition for Audio, Text, and Adjustment clips
public struct MultiTrackTimelineView: View {
    @EnvironmentObject private var appState: AppState
    @State private var baseZoom: CGFloat?

    public let onAddVideo: () -> Void
    public let onAddAudio: () -> Void

    private let leadingInset: CGFloat = 56

    public init(onAddVideo: @escaping () -> Void = {}, onAddAudio: @escaping () -> Void = {}) {
        self.onAddVideo = onAddVideo
        self.onAddAudio = onAddAudio
    }

    public var body: some View {
        GeometryReader { geo in
            let project = appState.activeProject
            let totalDuration = max(10.0, (project?.duration ?? 0.0) + 6.0)
            let pps = appState.timelineZoom
            let contentWidth = max(geo.size.width, leadingInset * 2 + CGFloat(totalDuration) * pps)
            let playheadX = leadingInset + CGFloat(appState.currentTime) * pps

            ZStack(alignment: .topLeading) {
                AuracutTheme.background
                    .contentShape(Rectangle())
                    .onTapGesture {
                        appState.deselectClip()
                    }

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
        case .primaryVideo:
            ZStack(alignment: .leading) {
                // Classic CapCut Mute Clip Audio button on the left of the Main Track
                Button {
                    appState.togglePrimaryTrackMute()
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: appState.isPrimaryTrackMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(appState.isPrimaryTrackMuted ? AuracutTheme.accentCoral : .white)
                        Text(appState.isPrimaryTrackMuted ? "Muted" : "Mute")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(AuracutTheme.textSecondary)
                    }
                    .frame(width: 42, height: 54)
                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .offset(x: 6)

                VideoTrackRow(track: track, projectId: projectId, pixelsPerSecond: pps, leadingInset: leadingInset)

                // CapCut-style "+" button at the end of the main storyline
                let endX = leadingInset + CGFloat(track.duration) * pps + (track.clips.isEmpty ? 0 : 12)
                Button(action: onAddVideo) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 17, weight: .bold))
                        if track.clips.isEmpty {
                            Text("Add Video / Photo")
                                .font(.subheadline.bold())
                        }
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, track.clips.isEmpty ? 16 : 12)
                    .frame(height: 52)
                    .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 11))
                }
                .buttonStyle(.plain)
                .offset(x: endX)
            }
            .frame(width: contentWidth, height: 64, alignment: .leading)

        case .overlay:
            if !track.clips.isEmpty {
                VideoTrackRow(track: track, projectId: projectId, pixelsPerSecond: pps, leadingInset: leadingInset)
                    .frame(width: contentWidth, alignment: .leading)
            }

        case .audio:
            ZStack(alignment: .leading) {
                if track.clips.isEmpty {
                    Button(action: onAddAudio) {
                        HStack(spacing: 6) {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 12, weight: .bold))
                            Text("+ Add audio / song from Photos")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(AuracutTheme.accentCyan)
                        .padding(.horizontal, 12)
                        .frame(height: 34)
                        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8)
                                .stroke(AuracutTheme.accentCyan.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        )
                    }
                    .buttonStyle(.plain)
                    .offset(x: leadingInset)
                } else {
                    ForEach(track.clips) { clip in
                        let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                        let w = max(32, CGFloat(clip.timelineDuration) * pps)
                        DraggableClipWrapper(
                            initialStartTime: clip.timelineStartTime,
                            pixelsPerSecond: pps,
                            onMove: { newStart in
                                appState.moveClip(id: clip.id, in: track.id, to: newStart)
                            }
                        ) {
                            AudioWaveformView(
                                clip: clip,
                                projectId: projectId,
                                width: w,
                                isSelected: appState.selectedClipID == clip.id
                            )
                            .onTapGesture {
                                appState.selectClip(clip, in: track)
                            }
                        }
                        .offset(x: x)
                    }
                }
            }
            .frame(width: contentWidth, height: track.clips.isEmpty ? 38 : 44, alignment: .leading)

        case .text:
            if !track.clips.isEmpty {
                ZStack(alignment: .leading) {
                    ForEach(track.clips) { clip in
                        let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                        let w = max(44, CGFloat(clip.timelineDuration) * pps)
                        let isSelected = appState.selectedClipID == clip.id
                        DraggableClipWrapper(
                            initialStartTime: clip.timelineStartTime,
                            pixelsPerSecond: pps,
                            onMove: { newStart in
                                appState.moveClip(id: clip.id, in: track.id, to: newStart)
                            }
                        ) {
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
                            .onTapGesture {
                                appState.selectClip(clip, in: track)
                                appState.activeSheet = (clip.type == .sticker) ? .animations : .textEditor
                            }
                        }
                        .offset(x: x)
                    }
                }
                .frame(width: contentWidth, height: 34, alignment: .leading)
            }

        case .adjustment:
            if !track.clips.isEmpty {
                ZStack(alignment: .leading) {
                    ForEach(track.clips) { clip in
                        let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                        let w = max(44, CGFloat(clip.timelineDuration) * pps)
                        let isSelected = appState.selectedClipID == clip.id
                        DraggableClipWrapper(
                            initialStartTime: clip.timelineStartTime,
                            pixelsPerSecond: pps,
                            onMove: { newStart in
                                appState.moveClip(id: clip.id, in: track.id, to: newStart)
                            }
                        ) {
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
                            .onTapGesture {
                                appState.selectClip(clip, in: track)
                                appState.activeSheet = .colorGrading
                            }
                        }
                        .offset(x: x)
                    }
                }
                .frame(width: contentWidth, height: 32, alignment: .leading)
            }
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

/// Enables smooth horizontal drag-to-reposition for overlay, audio, text, and adjustment clips.
private struct DraggableClipWrapper<Content: View>: View {
    let initialStartTime: Double
    let pixelsPerSecond: CGFloat
    let onMove: (Double) -> Void
    @ViewBuilder let content: () -> Content

    @State private var dragOriginTime: Double?

    var body: some View {
        content()
            .highPriorityGesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if dragOriginTime == nil {
                            dragOriginTime = initialStartTime
                        }
                        let deltaSec = Double(value.translation.width / max(10, pixelsPerSecond))
                        let nextTime = max(0.0, (dragOriginTime ?? initialStartTime) + deltaSec)
                        onMove(nextTime)
                    }
                    .onEnded { _ in
                        dragOriginTime = nil
                        HapticManager.shared.snapTick()
                    }
            )
    }
}
