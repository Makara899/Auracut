import SwiftUI

/// Renders a video or overlay track row with cached filmstrip thumbnails,
/// interactive trim handles, diamond keyframe markers, and transition badges.
public struct VideoTrackRow: View {
    @EnvironmentObject private var appState: AppState
    let track: Track
    let projectId: UUID
    let pixelsPerSecond: CGFloat
    let leadingInset: CGFloat

    public init(track: Track, projectId: UUID, pixelsPerSecond: CGFloat, leadingInset: CGFloat) {
        self.track = track
        self.projectId = projectId
        self.pixelsPerSecond = pixelsPerSecond
        self.leadingInset = leadingInset
    }

    public var body: some View {
        ZStack(alignment: .leading) {
            ForEach(Array(track.clips.enumerated()), id: \.element.id) { index, clip in
                let xOffset = leadingInset + CGFloat(clip.timelineStartTime) * pixelsPerSecond
                let clipWidth = max(32, CGFloat(clip.timelineDuration) * pixelsPerSecond)
                let isSelected = appState.selectedClipID == clip.id

                VideoClipTile(
                    clip: clip,
                    projectId: projectId,
                    width: clipWidth,
                    isSelected: isSelected,
                    isOverlayTrack: track.kind == .overlay,
                    pixelsPerSecond: pixelsPerSecond,
                    onSelect: { appState.selectClip(clip, in: track) },
                    onMoveOverlay: { newStart in
                        appState.moveClip(id: clip.id, in: track.id, to: newStart)
                    },
                    onTrimLeft: { deltaSeconds in
                        trimClipLeft(clip: clip, deltaSeconds: deltaSeconds)
                    },
                    onTrimRight: { deltaSeconds in
                        trimClipRight(clip: clip, deltaSeconds: deltaSeconds)
                    }
                )
                .offset(x: xOffset)

                // Transition junction badge between consecutive primary storyline clips
                if track.kind == .primaryVideo, index < track.clips.count - 1 {
                    Button {
                        appState.selectClip(clip, in: track)
                        appState.activeSheet = .transitions
                    } label: {
                        Image(systemName: clip.transitionOut != nil ? "sparkles" : "square.split.2x1")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(clip.transitionOut != nil ? .black : .white)
                            .frame(width: 22, height: 22)
                            .background(
                                clip.transitionOut != nil ? AuracutTheme.accentCyan : AuracutTheme.surfaceElevated,
                                in: RoundedRectangle(cornerRadius: 5)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.black, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .offset(x: xOffset + clipWidth - 11)
                    .zIndex(5)
                }
            }
        }
        .frame(height: track.kind == .primaryVideo ? 64 : 48, alignment: .leading)
    }

    private func trimClipLeft(clip: Clip, deltaSeconds: Double) {
        appState.mutateProject(recordUndo: false, rebuildComposition: true) { proj in
            guard let tIdx = proj.tracks.firstIndex(where: { $0.id == track.id }),
                  let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == clip.id }) else { return }
            var target = proj.tracks[tIdx].clips[cIdx]
            let sourceDelta = deltaSeconds * target.averageSpeed
            let newStart = min(max(0.0, target.sourceStartTime + sourceDelta), target.sourceStartTime + target.sourceTrimDuration - 0.15)
            let actualShift = newStart - target.sourceStartTime
            target.sourceStartTime = newStart
            target.sourceTrimDuration = max(0.15, target.sourceTrimDuration - actualShift)
            if track.kind != .primaryVideo {
                target.timelineStartTime = max(0.0, target.timelineStartTime + actualShift / target.averageSpeed)
            }
            proj.tracks[tIdx].clips[cIdx] = target
            if track.kind == .primaryVideo {
                proj.tracks[tIdx].packMagnetically()
            }
        }
    }

    private func trimClipRight(clip: Clip, deltaSeconds: Double) {
        appState.mutateProject(recordUndo: false, rebuildComposition: true) { proj in
            guard let tIdx = proj.tracks.firstIndex(where: { $0.id == track.id }),
                  let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == clip.id }) else { return }
            var target = proj.tracks[tIdx].clips[cIdx]
            let maxAvailable = target.type == .image ? 60.0 : max(0.15, target.sourceDuration - target.sourceStartTime)
            let newTrim = min(max(0.15, target.sourceTrimDuration + deltaSeconds * target.averageSpeed), maxAvailable)
            target.sourceTrimDuration = newTrim
            proj.tracks[tIdx].clips[cIdx] = target
            if track.kind == .primaryVideo {
                proj.tracks[tIdx].packMagnetically()
            }
        }
    }
}

private struct VideoClipTile: View {
    let clip: Clip
    let projectId: UUID
    let width: CGFloat
    let isSelected: Bool
    let isOverlayTrack: Bool
    let pixelsPerSecond: CGFloat
    let onSelect: () -> Void
    let onMoveOverlay: (Double) -> Void
    let onTrimLeft: (Double) -> Void
    let onTrimRight: (Double) -> Void

    @State private var filmstrip: [UIImage] = []
    @State private var dragStartTime: Double?

    var body: some View {
        ZStack(alignment: .leading) {
            // Filmstrip frames
            HStack(spacing: 0) {
                if filmstrip.isEmpty {
                    AuracutTheme.surfaceElevated
                        .overlay(
                            HStack(spacing: 4) {
                                Image(systemName: clip.type == .image ? "photo" : "film")
                                    .font(.caption2)
                                Text(clip.displayName)
                                    .font(.caption2.bold())
                                    .lineLimit(1)
                            }
                            .foregroundStyle(AuracutTheme.textSecondary)
                        )
                } else {
                    ForEach(Array(filmstrip.enumerated()), id: \.offset) { _, frame in
                        Image(uiImage: frame)
                            .resizable()
                            .scaledToFill()
                            .frame(width: max(24, width / CGFloat(filmstrip.count)), height: 60)
                            .clipped()
                    }
                }
            }
            .frame(width: width, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            // Speed / Reverse / AI Cutout badges
            VStack(alignment: .leading) {
                HStack(spacing: 4) {
                    if abs(clip.averageSpeed - 1.0) > 0.05 {
                        badge(String(format: "%.1fx", clip.averageSpeed), color: .black.opacity(0.72))
                    }
                    if clip.isReversed {
                        badge("REV", color: AuracutTheme.accentCoral)
                    }
                    if clip.aiBackgroundRemoval {
                        badge("AI", color: AuracutTheme.accentCyan, textColor: .black)
                    }
                }
                .padding(4)
                Spacer()
            }

            // Diamond keyframe markers along clip bottom
            ForEach(clip.keyframes) { kf in
                let kx = CGFloat(kf.timeOffset) * pixelsPerSecond
                if kx >= 4 && kx <= width - 4 {
                    Image(systemName: "diamond.fill")
                        .font(.system(size: 8))
                        .foregroundStyle(AuracutTheme.accentCyan)
                        .offset(x: kx - 4, y: 18)
                }
            }

            // Trim handles when selected
            if isSelected {
                HStack {
                    trimHandle(isLeft: true)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let deltaSec = Double(value.translation.width / max(10, pixelsPerSecond))
                                    if abs(deltaSec) > 0.03 {
                                        onTrimLeft(deltaSec)
                                    }
                                }
                        )
                    Spacer()
                    trimHandle(isLeft: false)
                        .gesture(
                            DragGesture()
                                .onChanged { value in
                                    let deltaSec = Double(value.translation.width / max(10, pixelsPerSecond))
                                    if abs(deltaSec) > 0.03 {
                                        onTrimRight(deltaSec)
                                    }
                                }
                        )
                }
                .frame(width: width, height: 60)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(isSelected ? Color.white : Color.white.opacity(0.16), lineWidth: isSelected ? 2.5 : 1)
        )
        .onTapGesture(perform: onSelect)
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    guard isOverlayTrack else { return }
                    if dragStartTime == nil { dragStartTime = clip.timelineStartTime }
                    let deltaSec = Double(value.translation.width / max(10, pixelsPerSecond))
                    onMoveOverlay(max(0.0, (dragStartTime ?? clip.timelineStartTime) + deltaSec))
                }
                .onEnded { _ in
                    if isOverlayTrack {
                        dragStartTime = nil
                        HapticManager.shared.snapTick()
                    }
                }
        )
        .task(id: "\(clip.activeMediaPath ?? "")_\(Int(width / 50))") {
            guard let url = ProjectPersistenceManager.shared.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: projectId) else {
                return
            }
            let tileCount = max(1, min(8, Int((width / 52.0).rounded(.up))))
            filmstrip = await ThumbnailCache.shared.filmstrip(
                for: url,
                startTime: clip.sourceStartTime,
                duration: clip.sourceTrimDuration,
                count: tileCount,
                targetWidth: 72
            )
        }
    }

    private func trimHandle(isLeft: Bool) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color.white)
            .frame(width: 18, height: 60)
            .overlay(
                Image(systemName: isLeft ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundStyle(.black)
            )
    }

    private func badge(_ text: String, color: Color, textColor: Color = .white) -> some View {
        Text(text)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(textColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color, in: Capsule())
    }
}
