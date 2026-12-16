import Foundation
import SwiftUI
import AVFoundation
import Combine

/// Dedicated high-frequency playback clock isolated from `AppState`.
/// Updating `currentTime` here ONLY redraws the tiny timecode label and moves the timeline `UIScrollView`,
/// eliminating full-screen SwiftUI re-renders during playback and scrubbing (massive iPhone 11 speedup!).
@MainActor
public final class PlaybackClock: ObservableObject {
    @Published public var currentTime: Double = 0.0
    public init() {}
}

public enum EditorToolSheet: String, Identifiable {
    case speed
    case colorGrading
    case keyframes
    case textEditor
    case filtersAndEffects
    case animations
    case stickers
    case captionLanguage
    case crop
    case audioTools
    case canvasAspect
    case transitions
    case export

    public var id: String { rawValue }
}

/// Central MVVM state coordinator for Auracut.
/// Owns the active `Project`, `AVPlayer` composition playback with throttled frame-accurate seeking,
/// undo/redo history, auto-save debouncing, and all NLE timeline editing commands.
@MainActor
public final class AppState: ObservableObject {
    // MARK: - Dashboard State
    @Published public var projectSummaries: [ProjectSummary] = []

    // MARK: - Active Editor State
    @Published public var activeProject: Project?
    @Published public var selectedTrackID: UUID?
    @Published public var selectedClipID: UUID?
    @Published public var activeSheet: EditorToolSheet?
    @Published public var isFullscreenPreview: Bool = false
    @Published public var isComparingOriginal: Bool = false
    @Published public var captionLanguage: CaptionLanguage = .english
    @Published public var quickExportSettings: ExportSettings = ExportSettings()

    // MARK: - Playback & Timeline State
    public let clock = PlaybackClock()
    public var currentTime: Double {
        get { clock.currentTime }
        set { clock.currentTime = newValue }
    }
    @Published public var isPlaying: Bool = false
    /// Points per second on the timeline (pinch-to-zoom range: 16 ... 220 pt/s).
    @Published public var timelineZoom: CGFloat = 64.0
    /// Incremented only on real project/selection/zoom edits so `NativeTimelineScrollContainer` skips redundant redraws.
    @Published public private(set) var timelineRevision: Int = 0
    @Published public var isBusy: Bool = false
    @Published public var busyMessage: String = ""
    @Published public var statusBanner: String?

    // MARK: - AVPlayer & Scrubbing
    public nonisolated(unsafe) let player = AVPlayer()
    nonisolated(unsafe) private var timeObserverToken: Any?
    private var isSeeking: Bool = false
    private var pendingSeekTime: Double?
    private var pendingSeekExact: Bool = false
    private var lastSeekDispatchTime: CFAbsoluteTime = 0
    private var isUsingHardwarePassthrough: Bool = false
    private var autoSaveTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?

    // MARK: - Undo / Redo Stacks
    @Published public private(set) var canUndo: Bool = false
    @Published public private(set) var canRedo: Bool = false
    private var undoStack: [Project] = []
    private var redoStack: [Project] = []
    private let maxUndoDepth = 35

    private let persistence = ProjectPersistenceManager.shared

    public init() {
        setupTimeObserver()
    }

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
    }

    // MARK: - Project Lifecycle

    public func refreshProjectSummaries() async {
        projectSummaries = await persistence.listProjectSummaries()
    }

    public func createNewProject(
        name: String = "Project \(Int.random(in: 100...999))",
        aspectRatio: AspectRatioPreset = .portrait9x16
    ) async {
        let project = Project(name: name, aspectRatio: aspectRatio)
        try? await persistence.save(project)
        await openProject(project)
        await refreshProjectSummaries()
    }

    public func openProject(id: UUID) async {
        do {
            let loaded = try await persistence.load(projectId: id)
            await openProject(loaded)
        } catch {
            showBanner("Unable to open project: \(error.localizedDescription)")
        }
    }

    public func openProject(_ project: Project) async {
        pause()
        undoStack.removeAll()
        redoStack.removeAll()
        updateUndoFlags()
        activeProject = project
        selectedTrackID = project.tracks.first?.id
        selectedClipID = project.tracks.first?.clips.first?.id
        currentTime = 0.0
        await rebuildPlayerComposition()
    }

    public func createProjectFromTemplate(_ template: ProjectTemplate) async {
        let project = template.makeProject()
        try? await persistence.save(project)
        await openProject(project)
        await refreshProjectSummaries()
    }

    public func renameProject(id: UUID, newName: String) async {
        try? await persistence.renameProject(projectId: id, newName: newName)
        await refreshProjectSummaries()
    }

    public func duplicateProject(id: UUID) async {
        _ = try? await persistence.duplicateProject(projectId: id)
        await refreshProjectSummaries()
    }

    public func closeActiveProject() async {
        pause()
        if let project = activeProject {
            try? await persistence.save(project)
            await persistence.cleanupUnusedMedia(for: project)
        }
        player.replaceCurrentItem(with: nil)
        activeProject = nil
        selectedClipID = nil
        selectedTrackID = nil
        activeSheet = nil
        isComparingOriginal = false
        await refreshProjectSummaries()
    }

    public func deleteProject(id: UUID) async {
        try? await persistence.deleteProject(projectId: id)
        await refreshProjectSummaries()
    }

    // MARK: - Selection Helpers

    public var selectedClip: Clip? {
        guard let project = activeProject, let clipID = selectedClipID else { return nil }
        for track in project.tracks {
            if let clip = track.clips.first(where: { $0.id == clipID }) {
                return clip
            }
        }
        return nil
    }

    public func selectClip(_ clip: Clip, in track: Track) {
        selectedTrackID = track.id
        selectedClipID = clip.id
        timelineRevision &+= 1
        HapticManager.shared.selectionChanged()
    }

    public func deselectClip() {
        selectedClipID = nil
        timelineRevision &+= 1
        HapticManager.shared.selectionChanged()
    }

    /// Toggles mute on the primary video track (classic CapCut left-of-timeline Mute Audio button).
    public func togglePrimaryTrackMute() {
        mutateProject { proj in
            let pIdx = proj.primaryTrackIndex
            proj.tracks[pIdx].isMuted.toggle()
        }
        HapticManager.shared.snapTick()
    }

    public var isPrimaryTrackMuted: Bool {
        guard let proj = activeProject, proj.tracks.indices.contains(proj.primaryTrackIndex) else { return false }
        return proj.tracks[proj.primaryTrackIndex].isMuted
    }

    /// 1-Tap CapCut-style Auto-Enhance color grading for the selected clip.
    public func autoEnhanceSelectedClipColor() {
        mutateSelectedClip { clip in
            clip.colorGrading = ColorGradingParameters(
                brightness: 0.04,
                contrast: 1.16,
                saturation: 1.18,
                exposure: 0.12,
                sharpen: 0.28,
                highlights: -0.10,
                shadows: 0.16,
                temperature: 0.06,
                tint: 0.0,
                vignette: 0.14,
                grain: 0.0
            )
        }
        showBanner("Auto-Enhanced clip colors!")
        HapticManager.shared.notifySuccess()
    }

    /// Replaces the selected clip's underlying video/photo media while preserving its duration,
    /// animations, keyframes, color grading, and beat-sync timing!
    public func replaceSelectedClipMedia(with url: URL) async {
        guard let project = activeProject, let oldClip = selectedClip else { return }
        isBusy = true
        busyMessage = "Replacing clip media..."
        defer { isBusy = false }

        do {
            let relPath = try await persistence.importMedia(from: url, into: project.id)
            let localURL = persistence.resolveMediaURL(relativePath: relPath, projectId: project.id)!
            let ext = url.pathExtension.lowercased()
            let isImage = ["jpg", "jpeg", "png", "heic", "webp"].contains(ext)
            var newDuration = oldClip.sourceTrimDuration
            if !isImage {
                let asset = AVURLAsset(url: localURL)
                if let cmDur = try? await asset.load(.duration) {
                    newDuration = max(0.2, CMTimeGetSeconds(cmDur))
                }
            }

            mutateSelectedClip { target in
                target.type = isImage ? .image : .video
                target.displayName = url.deletingPathExtension().lastPathComponent
                target.mediaRelativePath = relPath
                target.reversedMediaRelativePath = nil
                target.isReversed = false
                target.sourceDuration = newDuration
                target.sourceStartTime = 0
                target.sourceTrimDuration = isImage ? oldClip.sourceTrimDuration : min(oldClip.sourceTrimDuration, newDuration)
            }
            showBanner("Clip replaced (kept edits & timing)!")
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner("Replace failed: \(error.localizedDescription)")
        }
    }

    // MARK: - Mutation & Undo/Redo + Debounced Auto-Save

    public func mutateProject(
        recordUndo: Bool = true,
        rebuildComposition: Bool = true,
        _ mutation: (inout Project) -> Void
    ) {
        guard var project = activeProject else { return }
        if recordUndo {
            undoStack.append(project)
            if undoStack.count > maxUndoDepth { undoStack.removeFirst() }
            redoStack.removeAll()
            updateUndoFlags()
        }
        mutation(&project)
        project.updatedAt = Date()
        activeProject = project
        timelineRevision &+= 1
        LiveRenderState.shared.update(project: project, bypassEffects: isComparingOriginal)

        scheduleAutoSave()
        if rebuildComposition {
            scheduleCompositionRebuild()
        } else {
            refreshCurrentPreviewFrame()
        }
    }

    /// Lightweight visual-only mutation (color grading, filters, FX, transforms, opacity, masks, text)
    /// that updates `LiveRenderState` immediately WITHOUT tearing down `AVPlayerItem`!
    public func mutateSelectedClipVisual(
        recordUndo: Bool = false,
        _ mutation: (inout Clip) -> Void
    ) {
        // If we were in hardware passthrough mode (no compositor attached), attach the compositor once now!
        let needsAttach = isUsingHardwarePassthrough
        mutateSelectedClip(recordUndo: recordUndo, rebuildComposition: needsAttach, mutation)
    }

    private func refreshCurrentPreviewFrame() {
        guard !isPlaying, player.currentItem != nil else { return }
        let t = currentTime
        executeThrottledSeek(to: t)
    }

    /// Captures the current video frame at the playhead and sets it as the project's Cover thumbnail.
    public func setCurrentFrameAsProjectCover() async {
        guard let project = activeProject else { return }
        let primaryClips = project.tracks[project.primaryTrackIndex].clips
        let targetClip = primaryClips.first(where: { currentTime >= $0.timelineStartTime && currentTime <= $0.timelineEndTime }) ?? primaryClips.first
        guard let clip = targetClip,
              let url = persistence.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: project.id) else {
            showBanner("Add a video or photo first to set Cover.")
            return
        }
        let localTime = max(0.0, (currentTime - clip.timelineStartTime) * clip.averageSpeed + clip.sourceStartTime)
        if let thumb = await ThumbnailCache.shared.thumbnail(for: url, at: localTime, targetWidth: 360),
           let thumbRel = try? await persistence.saveThumbnail(thumb, for: project.id) {
            mutateProject(recordUndo: false, rebuildComposition: false) { $0.thumbnailRelativePath = thumbRel }
            showBanner("Updated project Cover thumbnail!")
            HapticManager.shared.notifySuccess()
        }
    }

    public func mutateSelectedClip(
        recordUndo: Bool = true,
        rebuildComposition: Bool = true,
        _ mutation: (inout Clip) -> Void
    ) {
        guard let clipID = selectedClipID else { return }
        mutateProject(recordUndo: recordUndo, rebuildComposition: rebuildComposition) { project in
            for tIdx in project.tracks.indices {
                if let cIdx = project.tracks[tIdx].clips.firstIndex(where: { $0.id == clipID }) {
                    mutation(&project.tracks[tIdx].clips[cIdx])
                    if project.tracks[tIdx].kind == .primaryVideo {
                        project.tracks[tIdx].packMagnetically()
                    }
                    break
                }
            }
        }
    }

    public func undo() {
        guard let previous = undoStack.popLast(), let current = activeProject else { return }
        redoStack.append(current)
        activeProject = previous
        updateUndoFlags()
        scheduleAutoSave()
        scheduleCompositionRebuild()
        HapticManager.shared.clipAction()
    }

    public func redo() {
        guard let next = redoStack.popLast(), let current = activeProject else { return }
        undoStack.append(current)
        activeProject = next
        updateUndoFlags()
        scheduleAutoSave()
        scheduleCompositionRebuild()
        HapticManager.shared.clipAction()
    }

    private func updateUndoFlags() {
        canUndo = !undoStack.isEmpty
        canRedo = !redoStack.isEmpty
    }

    private func scheduleAutoSave() {
        autoSaveTask?.cancel()
        guard let snapshot = activeProject else { return }
        autoSaveTask = Task {
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            try? await persistence.save(snapshot)
        }
    }

    private func scheduleCompositionRebuild() {
        rebuildTask?.cancel()
        rebuildTask = Task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await rebuildPlayerComposition()
        }
    }

    // MARK: - AVPlayer Composition & Throttled Frame-Accurate Scrubbing

    public func rebuildPlayerComposition() async {
        guard let project = activeProject else { return }
        let savedTime = currentTime
        let wasPlaying = isPlaying

        do {
            LiveRenderState.shared.update(project: project, bypassEffects: isComparingOriginal)
            let built = try await CompositionEngine.shared.buildComposition(
                for: project,
                baseHeight: 480, // Ultra-smooth 480p live preview on iPhone 11 (Export stays full 720p-4K!)
                frameRate: project.frameRate,
                bypassEffects: isComparingOriginal,
                isPreview: true
            )
            let item = AVPlayerItem(asset: built.composition)
            isUsingHardwarePassthrough = built.canUseHardwarePassthrough
            if !built.canUseHardwarePassthrough {
                item.videoComposition = built.videoComposition
            }
            item.audioMix = built.audioMix
            player.replaceCurrentItem(with: item)

            let clampedTime = min(savedTime, max(0.0, built.duration))
            await seekImmediately(to: clampedTime)
            if wasPlaying {
                player.play()
            }
        } catch {
            // Empty timeline or unreadable clip — safely clear player
            player.replaceCurrentItem(with: nil)
        }
    }

    private func setupTimeObserver() {
        // 20 Hz UI clock prevents SwiftUI 60Hz full-tree redraw storms on iPhone 11 while video plays at full 60fps
        let interval = CMTime(value: 1, timescale: 20)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self, !self.isSeeking else { return }
                let sec = CMTimeGetSeconds(time)
                if sec.isFinite {
                    self.currentTime = max(0.0, sec)
                    if let duration = self.activeProject?.duration, duration > 0, sec >= duration {
                        self.pause()
                    }
                }
            }
        }
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func play() {
        guard let project = activeProject, project.duration > 0 else { return }
        if currentTime >= project.duration - 0.05 {
            scrub(to: 0.0)
        }
        player.play()
        isPlaying = true
    }

    public func pause() {
        player.pause()
        isPlaying = false
    }

    /// Throttled fast playhead scrubbing: uses keyframe-assisted tolerance while dragging (ZERO freeze on iPhone 11!)
    /// and exact frame accuracy when `exact == true` (on finger release).
    public func scrub(to seconds: Double, exact: Bool = false) {
        let maxDur = max(0.0, activeProject?.duration ?? 0.0)
        let clamped = min(max(seconds, 0.0), maxDur)
        currentTime = clamped

        guard player.currentItem != nil else { return }
        let now = CFAbsoluteTimeGetCurrent()
        if !exact && (isSeeking || (now - lastSeekDispatchTime) < 0.055) {
            pendingSeekTime = clamped
            pendingSeekExact = false
            return
        }
        if isSeeking {
            pendingSeekTime = clamped
            pendingSeekExact = exact
            return
        }
        executeThrottledSeek(to: clamped, exact: exact)
    }

    private func executeThrottledSeek(to seconds: Double, exact: Bool = false) {
        isSeeking = true
        lastSeekDispatchTime = CFAbsoluteTimeGetCurrent()
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        let tolerance = exact
            ? CMTime(value: 1, timescale: 30)
            : CMTime(seconds: 0.15, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isSeeking = false
                if let pending = self.pendingSeekTime {
                    let wasExact = self.pendingSeekExact
                    self.pendingSeekTime = nil
                    self.pendingSeekExact = false
                    self.executeThrottledSeek(to: pending, exact: wasExact)
                }
            }
        }
    }

    private func seekImmediately(to seconds: Double) async {
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        await player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    // MARK: - Media Import & Timeline Editing Commands

    public func importVideoOrImage(from url: URL, asOverlay: Bool = false) async {
        guard let project = activeProject else { return }
        isBusy = true
        busyMessage = "Importing media..."
        defer { isBusy = false }

        do {
            let relPath = try await persistence.importMedia(from: url, into: project.id)
            let localURL = persistence.resolveMediaURL(relativePath: relPath, projectId: project.id)!

            let ext = url.pathExtension.lowercased()
            let isImage = ["jpg", "jpeg", "png", "heic", "webp"].contains(ext)
            var duration = 4.0
            if !isImage {
                let asset = AVURLAsset(url: localURL)
                if let cmDur = try? await asset.load(.duration) {
                    duration = max(0.2, CMTimeGetSeconds(cmDur))
                }
            }

            let targetKind: TrackKind = asOverlay ? .overlay : .primaryVideo
            let clip = Clip(
                type: isImage ? .image : .video,
                displayName: url.deletingPathExtension().lastPathComponent,
                mediaRelativePath: relPath,
                sourceDuration: duration,
                sourceStartTime: 0,
                sourceTrimDuration: duration,
                timelineStartTime: asOverlay ? currentTime : (project.tracks.first(where: { $0.kind == .primaryVideo })?.duration ?? 0.0)
            )

            // Generate project thumbnail if missing
            if project.thumbnailRelativePath == nil,
               let thumb = await ThumbnailCache.shared.thumbnail(for: localURL, at: 0.2, targetWidth: 320),
               let thumbRel = try? await persistence.saveThumbnail(thumb, for: project.id) {
                mutateProject(recordUndo: false, rebuildComposition: false) { $0.thumbnailRelativePath = thumbRel }
            }

            mutateProject { proj in
                if let idx = proj.tracks.firstIndex(where: { $0.kind == targetKind }) {
                    proj.tracks[idx].clips.append(clip)
                    if targetKind == .primaryVideo {
                        proj.tracks[idx].packMagnetically()
                    }
                    self.selectedTrackID = proj.tracks[idx].id
                    self.selectedClipID = clip.id
                }
            }
            HapticManager.shared.clipAction()
        } catch {
            showBanner("Import failed: \(error.localizedDescription)")
        }
    }

    public func importAudioFile(from url: URL) async {
        guard let project = activeProject else { return }
        do {
            let relPath = try await persistence.importMedia(from: url, into: project.id)
            let localURL = persistence.resolveMediaURL(relativePath: relPath, projectId: project.id)!
            let asset = AVURLAsset(url: localURL)
            let cmDur = (try? await asset.load(.duration)) ?? CMTime(seconds: 5, preferredTimescale: 600)
            let duration = max(0.2, CMTimeGetSeconds(cmDur))

            let waveform = await WaveformGenerator.shared.waveform(for: localURL)
            let clip = Clip(
                type: .audio,
                displayName: url.deletingPathExtension().lastPathComponent,
                mediaRelativePath: relPath,
                sourceDuration: duration,
                sourceStartTime: 0,
                sourceTrimDuration: duration,
                timelineStartTime: currentTime,
                beatMarkers: waveform.beatTimestamps
            )

            mutateProject { proj in
                if let idx = proj.tracks.firstIndex(where: { $0.kind == .audio }) {
                    proj.tracks[idx].clips.append(clip)
                    self.selectedTrackID = proj.tracks[idx].id
                    self.selectedClipID = clip.id
                }
            }
            HapticManager.shared.clipAction()
        } catch {
            showBanner("Audio import failed: \(error.localizedDescription)")
        }
    }

    /// Extracts a song / sound directly from a video selected from the user's Photos Library
    /// and places it onto the Audio track with automatic waveform + beat markers.
    public func importAudioFromPhotosVideo(from videoURL: URL) async {
        guard let project = activeProject else { return }
        isBusy = true
        busyMessage = "Extracting song from video..."
        defer { isBusy = false }

        do {
            let (relPath, duration) = try await AudioEngine.shared.extractAudio(from: videoURL, projectId: project.id)
            let audioURL = persistence.resolveMediaURL(relativePath: relPath, projectId: project.id)!
            let wf = await WaveformGenerator.shared.waveform(for: audioURL)

            let clip = Clip(
                type: .audio,
                displayName: "Song (\(formatShortDuration(duration)))",
                mediaRelativePath: relPath,
                sourceDuration: duration,
                sourceStartTime: 0,
                sourceTrimDuration: duration,
                timelineStartTime: currentTime,
                beatMarkers: wf.beatTimestamps
            )

            mutateProject { proj in
                if let idx = proj.tracks.firstIndex(where: { $0.kind == .audio }) {
                    proj.tracks[idx].clips.append(clip)
                    self.selectedTrackID = proj.tracks[idx].id
                    self.selectedClipID = clip.id
                }
            }
            showBanner("Added song from Photos video (\(wf.beatTimestamps.count) beats detected).")
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner("Could not extract audio: \(error.localizedDescription)")
        }
    }

    /// Renders offline voice effects (Chipmunk/Deep/Robot/Echo) and noise reduction onto the selected audio clip.
    public func applyAudioEffectsToSelectedClip() async {
        guard let project = activeProject,
              let clip = selectedClip,
              clip.type == .audio,
              let sourceURL = persistence.resolveMediaURL(relativePath: clip.mediaRelativePath, projectId: project.id) else {
            return
        }

        if clip.voiceEffect == .none && !clip.noiseReductionEnabled {
            mutateSelectedClip { $0.processedAudioRelativePath = nil }
            return
        }

        isBusy = true
        busyMessage = "Applying audio effect..."
        defer { isBusy = false }

        do {
            let processedRel = try await AudioEngine.shared.renderProcessedAudio(
                sourceURL: sourceURL,
                voiceEffect: clip.voiceEffect,
                noiseReduction: clip.noiseReductionEnabled,
                projectId: project.id
            )
            mutateSelectedClip { $0.processedAudioRelativePath = processedRel }
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner("Audio FX failed: \(error.localizedDescription)")
        }
    }

    /// Duplicates the currently selected clip immediately after it.
    public func duplicateSelectedClip() {
        guard let clip = selectedClip else {
            showBanner("Tap a clip first to duplicate.")
            return
        }
        var copy = clip
        copy.id = UUID()
        copy.timelineStartTime = clip.timelineEndTime
        mutateProject { proj in
            for tIdx in proj.tracks.indices {
                if let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == clip.id }) {
                    proj.tracks[tIdx].clips.insert(copy, at: cIdx + 1)
                    if proj.tracks[tIdx].kind == .primaryVideo {
                        proj.tracks[tIdx].packMagnetically()
                    }
                    self.selectedClipID = copy.id
                    break
                }
            }
        }
        HapticManager.shared.clipAction()
    }

    /// Moves a clip horizontally on non-magnetic tracks (Overlay, Audio, Text, Adjustment).
    public func moveClip(id: UUID, in trackID: UUID, to newStartTime: Double) {
        mutateProject(recordUndo: false, rebuildComposition: true) { proj in
            guard let tIdx = proj.tracks.firstIndex(where: { $0.id == trackID }),
                  proj.tracks[tIdx].kind != .primaryVideo,
                  let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == id }) else { return }
            proj.tracks[tIdx].clips[cIdx].timelineStartTime = max(0.0, newStartTime)
        }
    }

    private func formatShortDuration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// Splits the currently selected clip (or the primary clip under the playhead) at `currentTime`.
    public func splitSelectedClipAtPlayhead() {
        if selectedClip == nil, let project = activeProject {
            // Auto-select the primary clip under the playhead so Split always works effortlessly
            let primary = project.tracks[project.primaryTrackIndex]
            if let hit = primary.clips.first(where: { currentTime >= $0.timelineStartTime && currentTime <= $0.timelineEndTime }) {
                selectedTrackID = primary.id
                selectedClipID = hit.id
            }
        }
        guard let clip = selectedClip else {
            showBanner("Add or select a clip to split.")
            return
        }
        let localTimelineOffset = currentTime - clip.timelineStartTime
        guard localTimelineOffset > 0.1, localTimelineOffset < clip.timelineDuration - 0.1 else {
            showBanner("Move playhead inside the clip to split.")
            return
        }

        let sourceSplitDelta = localTimelineOffset * clip.averageSpeed

        mutateProject { proj in
            for tIdx in proj.tracks.indices {
                guard let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == clip.id }) else { continue }
                var left = proj.tracks[tIdx].clips[cIdx]
                var right = left
                right.id = UUID()

                left.sourceTrimDuration = max(0.05, sourceSplitDelta)
                right.sourceStartTime = left.sourceStartTime + sourceSplitDelta
                right.sourceTrimDuration = max(0.05, clip.sourceTrimDuration - sourceSplitDelta)
                right.timelineStartTime = currentTime
                right.transitionOut = clip.transitionOut
                left.transitionOut = nil

                proj.tracks[tIdx].clips[cIdx] = left
                proj.tracks[tIdx].clips.insert(right, at: cIdx + 1)
                if proj.tracks[tIdx].kind == .primaryVideo {
                    proj.tracks[tIdx].packMagnetically()
                }
                self.selectedClipID = right.id
                break
            }
        }
        HapticManager.shared.clipAction()
    }

    /// Deletes the selected clip (with magnetic ripple delete on the primary video track).
    public func deleteSelectedClip() {
        guard let clipID = selectedClipID else { return }
        mutateProject { proj in
            for tIdx in proj.tracks.indices {
                if let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == clipID }) {
                    proj.tracks[tIdx].clips.remove(at: cIdx)
                    if proj.tracks[tIdx].kind == .primaryVideo {
                        proj.tracks[tIdx].packMagnetically()
                    }
                    break
                }
            }
        }
        selectedClipID = nil
        HapticManager.shared.clipAction()
    }

    /// Extracts a 3-second freeze frame at the playhead and inserts it into the storyline.
    public func insertFreezeFrame() async {
        guard let project = activeProject, let clip = selectedClip, clip.type == .video else { return }
        isBusy = true
        busyMessage = "Extracting freeze frame..."
        defer { isBusy = false }

        do {
            let relPath = try await CompositionEngine.shared.extractFreezeFrame(
                from: clip,
                at: currentTime,
                projectId: project.id
            )
            let freeze = Clip(
                type: .image,
                displayName: "Freeze Frame",
                mediaRelativePath: relPath,
                sourceDuration: 3.0,
                sourceStartTime: 0,
                sourceTrimDuration: 3.0,
                timelineStartTime: currentTime,
                isFreezeFrame: true
            )
            mutateProject { proj in
                let pIdx = proj.primaryTrackIndex
                proj.tracks[pIdx].clips.append(freeze)
                proj.tracks[pIdx].packMagnetically()
                self.selectedClipID = freeze.id
            }
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner("Freeze frame failed: \(error.localizedDescription)")
        }
    }

    /// Reverses the selected video clip via `AVAssetReader`/`AVAssetWriter`.
    public func toggleReverseSelectedClip() async {
        guard let project = activeProject, let clip = selectedClip, clip.type == .video else { return }
        if clip.isReversed {
            mutateSelectedClip { $0.isReversed = false }
            return
        }
        if clip.reversedMediaRelativePath != nil {
            mutateSelectedClip { $0.isReversed = true }
            return
        }

        isBusy = true
        busyMessage = "Generating reversed clip..."
        defer { isBusy = false }

        do {
            let revRelPath = try await CompositionEngine.shared.generateReversedVideo(for: clip, projectId: project.id)
            mutateSelectedClip {
                $0.reversedMediaRelativePath = revRelPath
                $0.isReversed = true
            }
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner("Reverse failed: \(error.localizedDescription)")
        }
    }

    /// Extracts audio from the selected video clip onto an audio track and mutes the original video.
    public func extractAudioFromSelectedClip() async {
        guard let project = activeProject,
              let clip = selectedClip,
              clip.type == .video,
              let url = persistence.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: project.id) else { return }

        isBusy = true
        busyMessage = "Extracting audio..."
        defer { isBusy = false }

        do {
            let (relPath, duration) = try await AudioEngine.shared.extractAudio(from: url, projectId: project.id)
            let audioURL = persistence.resolveMediaURL(relativePath: relPath, projectId: project.id)!
            let wf = await WaveformGenerator.shared.waveform(for: audioURL)

            let audioClip = Clip(
                type: .audio,
                displayName: "\(clip.displayName) (Audio)",
                mediaRelativePath: relPath,
                sourceDuration: duration,
                sourceStartTime: clip.sourceStartTime,
                sourceTrimDuration: clip.sourceTrimDuration,
                timelineStartTime: clip.timelineStartTime,
                beatMarkers: wf.beatTimestamps
            )

            mutateProject { proj in
                // Mute source video clip
                for tIdx in proj.tracks.indices {
                    if let cIdx = proj.tracks[tIdx].clips.firstIndex(where: { $0.id == clip.id }) {
                        proj.tracks[tIdx].clips[cIdx].isMuted = true
                    }
                }
                if let aIdx = proj.tracks.firstIndex(where: { $0.kind == .audio }) {
                    proj.tracks[aIdx].clips.append(audioClip)
                    self.selectedTrackID = proj.tracks[aIdx].id
                    self.selectedClipID = audioClip.id
                }
            }
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner(error.localizedDescription)
        }
    }

    /// Imports multiple videos or photos at once (Multi-Select Import).
    public func importMultipleMedia(urls: [URL], asOverlay: Bool = false) async {
        guard !urls.isEmpty else { return }
        for url in urls {
            await importVideoOrImage(from: url, asOverlay: asOverlay)
        }
    }

    /// Reorders the selected primary video clip left (-1) or right (+1).
    public func reorderSelectedClip(direction: Int) {
        guard let clipID = selectedClipID else {
            showBanner("Tap a clip first to move it.")
            return
        }
        mutateProject { proj in
            let pIdx = proj.primaryTrackIndex
            guard let idx = proj.tracks[pIdx].clips.firstIndex(where: { $0.id == clipID }) else { return }
            let newIdx = idx + direction
            guard proj.tracks[pIdx].clips.indices.contains(newIdx) else { return }
            proj.tracks[pIdx].clips.swapAt(idx, newIdx)
            proj.tracks[pIdx].packMagnetically()
        }
        HapticManager.shared.snapTick()
    }

    /// 1-Tap Auto Beat-Sync: snaps primary video/photo clip durations to match yellow beat intervals from the audio track!
    public func autoSyncClipsToBeats() {
        guard let project = activeProject else { return }
        let primaryClips = project.tracks[project.primaryTrackIndex].clips
        guard !primaryClips.isEmpty else {
            showBanner("Add photos or videos first before syncing to beats.")
            return
        }
        let allBeats: [Double] = project.tracks
            .filter { $0.kind == .audio }
            .flatMap(\.clips)
            .flatMap { clip in
                clip.beatMarkers.map { clip.timelineStartTime + $0 }
            }
            .sorted()

        guard allBeats.count >= 2 else {
            showBanner("Add a song with detected beats first (Audio → From Photos).")
            return
        }

        // Group every 2 beats for energetic TikTok/Reels pacing (~0.6s–1.4s per clip)
        let strideStep = allBeats.count >= primaryClips.count * 2 ? 2 : 1
        var cutPoints: [Double] = [0.0]
        var idx = strideStep
        while idx < allBeats.count {
            if allBeats[idx] - (cutPoints.last ?? 0.0) >= 0.35 {
                cutPoints.append(allBeats[idx])
            }
            idx += strideStep
        }

        mutateProject { proj in
            let pIdx = proj.primaryTrackIndex
            for i in proj.tracks[pIdx].clips.indices {
                guard i + 1 < cutPoints.count else { break }
                let targetDur = max(0.3, cutPoints[i + 1] - cutPoints[i])
                let clip = proj.tracks[pIdx].clips[i]
                let clampedSourceDur = clip.type == .image ? targetDur : min(clip.sourceDuration - clip.sourceStartTime, targetDur * clip.averageSpeed)
                proj.tracks[pIdx].clips[i].sourceTrimDuration = max(0.25, clampedSourceDur)
            }
            proj.tracks[pIdx].packMagnetically()
        }
        showBanner("Synced \(primaryClips.count) clips to song beats!")
        HapticManager.shared.notifySuccess()
    }

    public func flipSelectedClipHorizontal() {
        mutateSelectedClip { $0.transform.flipHorizontal.toggle() }
        HapticManager.shared.snapTick()
    }

    public func flipSelectedClipVertical() {
        mutateSelectedClip { $0.transform.flipVertical.toggle() }
        HapticManager.shared.snapTick()
    }

    public func rotateSelectedClip90() {
        mutateSelectedClip {
            $0.transform.rotation = ($0.transform.rotation + 90.0).truncatingRemainder(dividingBy: 360.0)
        }
        HapticManager.shared.snapTick()
    }

    public func addStickerClip(emoji: String, faceTracked: Bool) {
        let clip = Clip(
            type: .sticker,
            displayName: faceTracked ? "\(emoji) (Face)" : emoji,
            sourceDuration: 3.5,
            sourceStartTime: 0,
            sourceTrimDuration: 3.5,
            timelineStartTime: currentTime,
            stickerSymbol: emoji,
            faceTracked: faceTracked
        )
        mutateProject { proj in
            if let idx = proj.tracks.firstIndex(where: { $0.kind == .text }) {
                proj.tracks[idx].clips.append(clip)
                self.selectedTrackID = proj.tracks[idx].id
                self.selectedClipID = clip.id
            }
        }
        HapticManager.shared.clipAction()
    }

    public func toggleBeforeAfterCompare() {
        isComparingOriginal.toggle()
        LiveRenderState.shared.update(project: activeProject, bypassEffects: isComparingOriginal)
        refreshCurrentPreviewFrame()
        HapticManager.shared.selectionChanged()
    }

    /// Runs `SFSpeechRecognizer` auto-captioning on the selected clip and places synced Karaoke subtitle blocks on the text track.
    public func runAutoCaptions(language: CaptionLanguage? = nil) async {
        let lang = language ?? captionLanguage
        captionLanguage = lang
        guard let project = activeProject,
              let clip = selectedClip ?? project.tracks[project.primaryTrackIndex].clips.first,
              let mediaURL = persistence.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: project.id) else {
            showBanner("Select a video or audio clip with dialogue first.")
            return
        }

        isBusy = true
        busyMessage = "Transcribing \(lang.displayName)..."
        defer { isBusy = false }

        do {
            let captionClips = try await AutoCaptionService.shared.generateCaptions(
                for: mediaURL,
                sourceStartTime: clip.sourceStartTime,
                sourceTrimDuration: clip.sourceTrimDuration,
                clipSpeed: clip.averageSpeed,
                clipTimelineStart: clip.timelineStartTime,
                locale: Locale(identifier: lang.rawValue)
            )
            guard !captionClips.isEmpty else {
                showBanner("No speech detected in the selected clip.")
                return
            }
            mutateProject { proj in
                if let tIdx = proj.tracks.firstIndex(where: { $0.kind == .text }) {
                    proj.tracks[tIdx].clips.append(contentsOf: captionClips)
                    self.selectedTrackID = proj.tracks[tIdx].id
                    self.selectedClipID = captionClips.first?.id
                }
            }
            showBanner("Generated \(captionClips.count) Karaoke caption blocks (\(lang.displayName)).")
            HapticManager.shared.notifySuccess()
        } catch {
            showBanner("Auto-Captions: \(error.localizedDescription)")
        }
    }

    /// Adds a new text overlay clip at the current playhead.
    public func addTextOverlay(style: TextOverlayStyle = TextOverlayStyle()) {
        let clip = Clip(
            type: .text,
            displayName: style.text,
            sourceDuration: 3.0,
            sourceStartTime: 0,
            sourceTrimDuration: 3.0,
            timelineStartTime: currentTime,
            textStyle: style
        )
        mutateProject { proj in
            if let idx = proj.tracks.firstIndex(where: { $0.kind == .text }) {
                proj.tracks[idx].clips.append(clip)
                self.selectedTrackID = proj.tracks[idx].id
                self.selectedClipID = clip.id
            }
        }
        activeSheet = .textEditor
    }

    /// Adds a global adjustment layer at the current playhead.
    public func addAdjustmentLayer() {
        let clip = Clip(
            type: .adjustment,
            displayName: "Adjustment Layer",
            sourceDuration: 4.0,
            sourceStartTime: 0,
            sourceTrimDuration: 4.0,
            timelineStartTime: currentTime
        )
        mutateProject { proj in
            if let idx = proj.tracks.firstIndex(where: { $0.kind == .adjustment }) {
                proj.tracks[idx].clips.append(clip)
                self.selectedTrackID = proj.tracks[idx].id
                self.selectedClipID = clip.id
            }
        }
        activeSheet = .colorGrading
    }

    /// Adds a diamond keyframe at the current playhead for the specified property.
    public func toggleKeyframe(for property: KeyframeProperty, value: Double, curve: InterpolationCurve = .easeInOut) {
        guard let clip = selectedClip else { return }
        let localTime = max(0.0, min(clip.timelineDuration, currentTime - clip.timelineStartTime))

        mutateSelectedClip { target in
            if let existingIdx = target.keyframes.firstIndex(where: {
                $0.property == property && abs($0.timeOffset - localTime) < 0.08
            }) {
                target.keyframes.remove(at: existingIdx)
            } else {
                target.keyframes.append(
                    Keyframe(property: property, timeOffset: localTime, value: value, curve: curve)
                )
            }
        }
        HapticManager.shared.snapTick()
    }

    public func showBanner(_ message: String) {
        statusBanner = message
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if self.statusBanner == message {
                self.statusBanner = nil
            }
        }
    }
}
