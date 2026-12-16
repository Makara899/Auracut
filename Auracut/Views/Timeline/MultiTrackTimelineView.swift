import SwiftUI

/// Authentic 100% CapCut Multi-Track Timeline:
/// - FIXED-CENTER crisp white playhead — drag/scrub the timeline smoothly underneath it!
/// - Left of clip 1: stacked CapCut `Cover` + `Mute` buttons
/// - Right of last clip: crisp white rounded `+` square button
/// - Pinch-to-zoom time scaling + haptic ticks at clip boundaries
public struct MultiTrackTimelineView: View {
    @EnvironmentObject private var appState: AppState
    @State private var baseZoom: CGFloat?
    @State private var scrubOriginTime: Double?
    @State private var lastSnapEdgeIndex: Int = -1

    public let onAddVideo: () -> Void
    public let onAddAudio: () -> Void

    public init(onAddVideo: @escaping () -> Void = {}, onAddAudio: @escaping () -> Void = {}) {
        self.onAddVideo = onAddVideo
        self.onAddAudio = onAddAudio
    }

    public var body: some View {
        GeometryReader { geo in
            let project = appState.activeProject
            let halfWidth = geo.size.width * 0.5
            let totalDuration = max(10.0, (project?.duration ?? 0.0) + 6.0)
            let pps = appState.timelineZoom
            let contentWidth = halfWidth * 2 + CGFloat(totalDuration) * pps
            // Offset timeline left so `appState.currentTime` sits dead-center under the fixed white playhead!
            let timelineOffsetX = -CGFloat(appState.currentTime) * pps

            ZStack(alignment: .topLeading) {
                AuracutTheme.background
                    .contentShape(Rectangle())
                    .onTapGesture {
                        appState.deselectClip()
                    }

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 8) {
                        // CapCut-style time ruler
                        timeRuler(duration: totalDuration, pps: pps, leadingInset: halfWidth, width: contentWidth)

                        if let project {
                            ForEach(project.tracks) { track in
                                trackRow(for: track, projectId: project.id, pps: pps, leadingInset: halfWidth, contentWidth: contentWidth)
                            }
                        }
                    }
                    .frame(width: contentWidth, alignment: .topLeading)
                    .offset(x: timelineOffsetX)
                    .padding(.bottom, 28)
                }
                .contentShape(Rectangle())
                // Smooth CapCut horizontal timeline drag underneath the fixed-center playhead
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { value in
                            if scrubOriginTime == nil {
                                appState.pause()
                                scrubOriginTime = appState.currentTime
                            }
                            let deltaSec = -Double(value.translation.width / max(10, pps))
                            let targetSec = max(0.0, (scrubOriginTime ?? 0.0) + deltaSec)
                            checkSnapHaptic(at: targetSec, project: project)
                            appState.scrub(to: targetSec)
                        }
                        .onEnded { _ in
                            scrubOriginTime = nil
                            lastSnapEdgeIndex = -1
                        }
                )
                .simultaneousGesture(pinchToZoomGesture)

                // FIXED-CENTER CapCut white playhead needle!
                PlayheadView(
                    xPosition: halfWidth,
                    height: geo.size.height
                )
            }
            .clipped()
        }
    }

    private func checkSnapHaptic(at time: Double, project: Project?) {
        guard let clips = project?.tracks[project?.primaryTrackIndex ?? 0].clips else { return }
        for (idx, clip) in clips.enumerated() {
            if abs(time - clip.timelineStartTime) < 0.04 || abs(time - clip.timelineEndTime) < 0.04 {
                if lastSnapEdgeIndex != idx {
                    lastSnapEdgeIndex = idx
                    HapticManager.shared.snapTick()
                }
                return
            }
        }
        lastSnapEdgeIndex = -1
    }

    private func timeRuler(duration: Double, pps: CGFloat, leadingInset: CGFloat, width: CGFloat) -> some View {
        let stepSeconds: Double = pps >= 110 ? 0.5 : (pps >= 50 ? 1.0 : 2.0)

        return Canvas { context, size in
            var t = 0.0
            while t <= duration {
                let x = leadingInset + CGFloat(t) * pps
                let isMajor = abs(t.truncatingRemainder(dividingBy: stepSeconds * 2)) < 0.01
                if isMajor {
                    let label = String(format: "%02d:%02d", Int(t) / 60, Int(t) % 60)
                    context.draw(
                        Text(label)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(AuracutTheme.textSecondary),
                        at: CGPoint(x: x, y: 10)
                    )
                } else {
                    let dot = CGRect(x: x - 1.2, y: 9, width: 2.4, height: 2.4)
                    context.fill(Path(ellipseIn: dot), with: .color(AuracutTheme.textMuted))
                }
                t += stepSeconds
            }
        }
        .frame(width: width, height: 22)
    }

    @ViewBuilder
    private func trackRow(for track: Track, projectId: UUID, pps: CGFloat, leadingInset: CGFloat, contentWidth: CGFloat) -> some View {
        switch track.kind {
        case .primaryVideo:
            ZStack(alignment: .leading) {
                // Classic CapCut Left Anchor: stacked Cover + Mute buttons right beside clip 1
                HStack(spacing: 6) {
                    Button {
                        appState.togglePrimaryTrackMute()
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: appState.isPrimaryTrackMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(appState.isPrimaryTrackMuted ? AuracutTheme.accentCoral : .white)
                            Text(appState.isPrimaryTrackMuted ? "Muted" : "Mute")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(AuracutTheme.textSecondary)
                        }
                        .frame(width: 40, height: 56)
                        .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)

                    Button {
                        Task { await appState.setCurrentFrameAsProjectCover() }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: "photo.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                            Text("Cover")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(AuracutTheme.textSecondary)
                        }
                        .frame(width: 40, height: 56)
                        .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                }
                .offset(x: leadingInset - 94)

                VideoTrackRow(track: track, projectId: projectId, pixelsPerSecond: pps, leadingInset: leadingInset)

                // Classic CapCut crisp white "+" square button at the end of the storyline
                let endX = leadingInset + CGFloat(track.duration) * pps + (track.clips.isEmpty ? 0 : 12)
                Button(action: onAddVideo) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 18, weight: .bold))
                        if track.clips.isEmpty {
                            Text("Add Video / Photo")
                                .font(.subheadline.bold())
                        }
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, track.clips.isEmpty ? 16 : 0)
                    .frame(width: track.clips.isEmpty ? nil : 42, height: 42)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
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
                            Image(systemName: "music.note")
                                .font(.system(size: 12, weight: .bold))
                            Text("+ Add audio")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(AuracutTheme.textPrimary)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 7))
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
            .frame(width: contentWidth, height: track.clips.isEmpty ? 36 : 44, alignment: .leading)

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
                                Image(systemName: clip.type == .sticker ? "face.smiling" : "textformat")
                                    .font(.system(size: 10, weight: .bold))
                                Text(clip.textStyle?.text ?? clip.displayName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .frame(width: w, height: 30, alignment: .leading)
                            .background(Color(hex: 0x6C3483), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isSelected ? Color.white : Color.white.opacity(0.2), lineWidth: isSelected ? 2 : 1)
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
                            .background(Color(hex: 0x4A4518), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6)
                                    .stroke(isSelected ? Color.white : Color.yellow.opacity(0.4), lineWidth: isSelected ? 2 : 1)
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
                if abs(next - appState.timelineZoom) > 14 {
                    HapticManager.shared.snapTick()
                }
                appState.timelineZoom = next
            }
            .onEnded { _ in
                baseZoom = nil
            }
    }
}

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
