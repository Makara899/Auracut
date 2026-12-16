import SwiftUI
import UIKit

/// Authentic 100% CapCut Multi-Track Timeline powered by native UIKit `UIScrollView`:
/// - Silky 60fps/120fps native horizontal & vertical scrolling with momentum physics (ZERO SwiftUI gesture conflicts!)
/// - FIXED-CENTER crisp white playhead — drag left/right anywhere on the timeline to scrub smoothly!
/// - Fast keyframe-assisted scrubbing while dragging + exact frame snap when you lift your finger (zero iPhone 11 freeze!)
/// - Left of clip 1: stacked CapCut `Cover` + `Mute` buttons; Right of last clip: crisp white `+` square button
public struct MultiTrackTimelineView: View {
    @EnvironmentObject private var appState: AppState
    @State private var baseZoom: CGFloat?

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

            ZStack(alignment: .topLeading) {
                AuracutTheme.background

                // Native 2D UIScrollView for silky horizontal + vertical CapCut timeline scrolling!
                NativeTimelineScrollContainer(
                    contentWidth: contentWidth,
                    currentTime: appState.currentTime,
                    isPlaying: appState.isPlaying,
                    pixelsPerSecond: pps,
                    onBeginUserScroll: {
                        appState.pause()
                    },
                    onScrubTime: { newTime, exact in
                        appState.scrub(to: newTime, exact: exact)
                    }
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        timeRuler(duration: totalDuration, pps: pps, leadingInset: halfWidth, width: contentWidth)

                        if let project {
                            ForEach(project.tracks) { track in
                                trackRow(for: track, projectId: project.id, pps: pps, leadingInset: halfWidth, contentWidth: contentWidth)
                            }
                        }
                    }
                    .frame(width: contentWidth, alignment: .topLeading)
                    .padding(.bottom, 32)
                    .background(
                        AuracutTheme.background
                            .contentShape(Rectangle())
                            .onTapGesture {
                                appState.deselectClip()
                            }
                    )
                    .environmentObject(appState)
                }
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
                // Classic CapCut Left Anchor: stacked Mute + Cover buttons right beside clip 1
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
            }
            .frame(width: contentWidth, height: track.clips.isEmpty ? 36 : 44, alignment: .leading)

        case .text:
            if !track.clips.isEmpty {
                ZStack(alignment: .leading) {
                    ForEach(track.clips) { clip in
                        let x = leadingInset + CGFloat(clip.timelineStartTime) * pps
                        let w = max(44, CGFloat(clip.timelineDuration) * pps)
                        let isSelected = appState.selectedClipID == clip.id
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
                        .offset(x: x)
                        .onTapGesture {
                            appState.selectClip(clip, in: track)
                            appState.activeSheet = (clip.type == .sticker) ? .animations : .textEditor
                        }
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
                        .offset(x: x)
                        .onTapGesture {
                            appState.selectClip(clip, in: track)
                            appState.activeSheet = .colorGrading
                        }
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

// MARK: - Native UIKit UIScrollView Host for Zero-Lag CapCut Left/Right Scrubbing

private struct NativeTimelineScrollContainer<Content: View>: UIViewRepresentable {
    let contentWidth: CGFloat
    let currentTime: Double
    let isPlaying: Bool
    let pixelsPerSecond: CGFloat
    let onBeginUserScroll: () -> Void
    let onScrubTime: (Double, Bool) -> Void
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.backgroundColor = .black
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.bounces = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.decelerationRate = .normal
        scrollView.delegate = context.coordinator

        let host = UIHostingController(rootView: content())
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(host.view)

        NSLayoutConstraint.activate([
            host.view.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            host.view.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            host.view.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor)
        ])

        context.coordinator.hostingController = host
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.hostingController?.rootView = content()

        // Sync UIScrollView offset to `currentTime` ONLY when the user isn't actively dragging/decelerating
        if !context.coordinator.isUserDragging && !scrollView.isDragging && !scrollView.isDecelerating {
            let desiredX = max(0, CGFloat(currentTime) * pixelsPerSecond)
            if abs(scrollView.contentOffset.x - desiredX) > 1.5 {
                context.coordinator.isProgrammaticScroll = true
                scrollView.setContentOffset(CGPoint(x: desiredX, y: scrollView.contentOffset.y), animated: false)
                context.coordinator.isProgrammaticScroll = false
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: NativeTimelineScrollContainer
        var hostingController: UIHostingController<Content>?
        var isUserDragging: Bool = false
        var isProgrammaticScroll: Bool = false

        init(parent: NativeTimelineScrollContainer) {
            self.parent = parent
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            isUserDragging = true
            parent.onBeginUserScroll()
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !isProgrammaticScroll, (isUserDragging || scrollView.isDragging || scrollView.isDecelerating) else {
                return
            }
            let time = max(0.0, Double(scrollView.contentOffset.x / max(1, parent.pixelsPerSecond)))
            parent.onScrubTime(time, false)
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                isUserDragging = false
                let time = max(0.0, Double(scrollView.contentOffset.x / max(1, parent.pixelsPerSecond)))
                parent.onScrubTime(time, true)
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            isUserDragging = false
            let time = max(0.0, Double(scrollView.contentOffset.x / max(1, parent.pixelsPerSecond)))
            parent.onScrubTime(time, true)
        }
    }
}
