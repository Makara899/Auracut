import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

private enum DockCategory {
    case root
    case edit
    case audio
    case text
}

/// Main CapCut-style NLE studio workspace combining:
/// Top Bar + Metal Video Preview Canvas + Transport Controls + Multi-Track Timeline + 2-Level CapCut Bottom Dock.
public struct EditorMainView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var audioEngine = AudioEngine.shared

    @State private var dockCategory: DockCategory = .root
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var selectedSongVideoItem: PhotosPickerItem?
    @State private var importAsOverlay: Bool = false
    @State private var showingMediaPicker: Bool = false
    @State private var showingSongFromPhotosPicker: Bool = false
    @State private var showingAudioImporter: Bool = false

    public init() {}

    public var body: some View {
        ZStack {
            AuracutTheme.background.ignoresSafeArea()

            VStack(spacing: 0) {
                if !appState.isFullscreenPreview {
                    topStudioBar
                }

                // Video Preview Canvas (expands in fullscreen mode)
                VideoPreviewCanvas()
                    .frame(maxWidth: .infinity)
                    .frame(height: appState.isFullscreenPreview ? nil : 280)
                    .frame(maxHeight: appState.isFullscreenPreview ? .infinity : 280)

                playbackTransportBar

                if !appState.isFullscreenPreview {
                    // Multi-Track Timeline with inline "+ Add Video" and "+ Add Song" buttons
                    MultiTrackTimelineView(
                        onAddVideo: {
                            importAsOverlay = false
                            showingMediaPicker = true
                        },
                        onAddAudio: {
                            appState.activeSheet = .audioTools
                        }
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // Live voiceover recording banner when active
                    if audioEngine.isRecording {
                        liveRecordingBar
                    }

                    // Beginner-friendly 2-Level CapCut Bottom Tool Dock
                    bottomToolDock
                }
            }

            // Status toast banner
            if let banner = appState.statusBanner {
                VStack {
                    Text(banner)
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(AuracutTheme.surfaceElevated, in: Capsule())
                        .overlay(Capsule().stroke(AuracutTheme.accentCyan.opacity(0.6), lineWidth: 1))
                        .padding(.top, 56)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // Busy progress overlay
            if appState.isBusy {
                ZStack {
                    Color.black.opacity(0.6).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(AuracutTheme.accentCyan)
                            .scaleEffect(1.2)
                        Text(appState.busyMessage)
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                    }
                    .padding(24)
                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        // Multi-Select Photos/Video Picker (up to 20 clips at once!)
        .photosPicker(
            isPresented: $showingMediaPicker,
            selection: $selectedPhotoItems,
            maxSelectionCount: 20,
            matching: .any(of: [.videos, .images])
        )
        .onChange(of: selectedPhotoItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let overlayFlag = importAsOverlay
            Task {
                var urls: [URL] = []
                for item in newItems {
                    if let url = try? await loadTransferableMediaURL(from: item) {
                        urls.append(url)
                    }
                }
                await appState.importMultipleMedia(urls: urls, asOverlay: overlayFlag)
                selectedPhotoItems = []
            }
        }
        // Photos Video Picker for Extracting Songs / Sounds directly from Camera Roll Videos
        .photosPicker(isPresented: $showingSongFromPhotosPicker, selection: $selectedSongVideoItem, matching: .videos)
        .onChange(of: selectedSongVideoItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let url = try? await loadTransferableMediaURL(from: newItem) {
                    await appState.importAudioFromPhotosVideo(from: url)
                }
                selectedSongVideoItem = nil
            }
        }
        // Files Picker for MP3 / M4A / WAV Audio
        .fileImporter(
            isPresented: $showingAudioImporter,
            allowedContentTypes: [.audio, .mp3, .mpeg4Audio, .wav]
        ) { result in
            if case .success(let url) = result {
                Task { await appState.importAudioFile(from: url) }
            }
        }
        .sheet(item: $appState.activeSheet) { sheet in
            toolSheetView(for: sheet)
                .environmentObject(appState)
        }
    }

    // MARK: - Top Studio Bar

    private var topStudioBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await appState.closeActiveProject() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(AuracutTheme.surface, in: Circle())
            }

            Button {
                appState.activeSheet = .canvasAspect
            } label: {
                HStack(spacing: 4) {
                    Text(appState.activeProject?.aspectRatio.rawValue ?? "9:16")
                        .font(.system(size: 12, weight: .bold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(AuracutTheme.surface, in: Capsule())
            }

            Spacer()

            Button { appState.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
                    .foregroundStyle(appState.canUndo ? .white : AuracutTheme.textMuted)
            }
            .disabled(!appState.canUndo)

            Button { appState.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
                    .foregroundStyle(appState.canRedo ? .white : AuracutTheme.textMuted)
            }
            .disabled(!appState.canRedo)

            Button {
                appState.pause()
                appState.activeSheet = .export
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 12, weight: .bold))
                    Text("Export")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(AuracutTheme.accentCyan, in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AuracutTheme.background)
    }

    // MARK: - Playback Transport Bar

    private var playbackTransportBar: some View {
        HStack {
            Text("\(formatTimecode(appState.currentTime)) / \(formatTimecode(appState.activeProject?.duration ?? 0))")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(AuracutTheme.textSecondary)

            Spacer()

            Button {
                appState.togglePlayPause()
                HapticManager.shared.selectionChanged()
            } label: {
                Image(systemName: appState.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 34)
            }

            Spacer()

            HStack(spacing: 14) {
                Button {
                    appState.toggleBeforeAfterCompare()
                } label: {
                    Image(systemName: appState.isComparingOriginal ? "eye.slash.fill" : "eye")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(appState.isComparingOriginal ? AuracutTheme.beatYellow : .white)
                }

                Button {
                    appState.splitSelectedClipAtPlayhead()
                } label: {
                    Image(systemName: "scissors")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(AuracutTheme.accentCyan)
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        appState.isFullscreenPreview.toggle()
                    }
                } label: {
                    Image(systemName: appState.isFullscreenPreview ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(AuracutTheme.surface)
    }

    // MARK: - Live Voiceover Recording Bar

    private var liveRecordingBar: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(AuracutTheme.accentCoral)
                .frame(width: 10, height: 10)
            Text(String(format: "REC %.1fs (%.0f dB)", audioEngine.recordingDuration, audioEngine.currentDecibels))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(.white)

            HStack(spacing: 2) {
                ForEach(Array(audioEngine.liveMeterHistory.suffix(24).enumerated()), id: \.offset) { _, level in
                    Capsule()
                        .fill(AuracutTheme.accentCoral)
                        .frame(width: 3, height: max(4, CGFloat(level) * 20))
                }
            }
            Spacer()
            Button("Stop") {
                stopAndAttachVoiceover()
            }
            .font(.caption.bold())
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AuracutTheme.accentCoral, in: Capsule())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(AuracutTheme.surfaceElevated)
    }

    // MARK: - Beginner-Friendly 2-Level CapCut Bottom Tool Dock

    private var bottomToolDock: some View {
        HStack(spacing: 0) {
            if dockCategory != .root {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        dockCategory = .root
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 48)
                        .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 10))
                }
                .padding(.leading, 10)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 20) {
                    switch dockCategory {
                    case .root:
                        dockButton("Edit", icon: "scissors") {
                            withAnimation(.easeInOut(duration: 0.16)) { dockCategory = .edit }
                        }
                        dockButton("Audio", icon: "music.note", tint: AuracutTheme.accentCyan) {
                            withAnimation(.easeInOut(duration: 0.16)) { dockCategory = .audio }
                        }
                        dockButton("Text", icon: "textformat") {
                            withAnimation(.easeInOut(duration: 0.16)) { dockCategory = .text }
                        }
                        dockButton("Overlay", icon: "square.on.square") {
                            importAsOverlay = true
                            showingMediaPicker = true
                        }
                        dockButton("Effects", icon: "wand.and.stars") {
                            appState.activeSheet = .filtersAndEffects
                        }
                        dockButton("Ratio", icon: "aspectratio") {
                            appState.activeSheet = .canvasAspect
                        }
                        dockButton("Adjust", icon: "slider.horizontal.3") {
                            appState.addAdjustmentLayer()
                        }

                    case .edit:
                        dockButton("Split", icon: "scissors", tint: AuracutTheme.accentCyan) {
                            appState.splitSelectedClipAtPlayhead()
                        }
                        dockButton("Animate", icon: "sparkles") {
                            appState.activeSheet = .animations
                        }
                        dockButton("Speed", icon: "gauge.with.dots.needle.67percent") {
                            appState.activeSheet = .speed
                        }
                        dockButton("Color", icon: "slider.horizontal.3") {
                            appState.activeSheet = .colorGrading
                        }
                        dockButton("Flip", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                            appState.flipSelectedClipHorizontal()
                        }
                        dockButton("Rotate 90°", icon: "rotate.right") {
                            appState.rotateSelectedClip90()
                        }
                        dockButton("Move ◀", icon: "arrow.left.square") {
                            appState.reorderSelectedClip(direction: -1)
                        }
                        dockButton("Move ▶", icon: "arrow.right.square") {
                            appState.reorderSelectedClip(direction: 1)
                        }
                        dockButton("Keyframes", icon: "diamond") {
                            appState.activeSheet = .keyframes
                        }
                        dockButton("Duplicate", icon: "plus.square.on.square") {
                            appState.duplicateSelectedClip()
                        }
                        dockButton("Reverse", icon: "arrow.uturn.left.circle") {
                            Task { await appState.toggleReverseSelectedClip() }
                        }
                        dockButton("Freeze", icon: "snowflake") {
                            Task { await appState.insertFreezeFrame() }
                        }
                        dockButton("Delete", icon: "trash", tint: AuracutTheme.accentCoral) {
                            appState.deleteSelectedClip()
                        }

                    case .audio:
                        dockButton("From Photos", icon: "photo.on.rectangle.angled", tint: AuracutTheme.accentCyan) {
                            showingSongFromPhotosPicker = true
                        }
                        dockButton("Beat Sync", icon: "bolt.fill", tint: AuracutTheme.beatYellow) {
                            appState.autoSyncClipsToBeats()
                        }
                        dockButton("Music File", icon: "folder.badge.plus") {
                            showingAudioImporter = true
                        }
                        dockButton("Voiceover", icon: "mic.fill", tint: audioEngine.isRecording ? AuracutTheme.accentCoral : .white) {
                            toggleVoiceoverRecording()
                        }
                        dockButton("Extract Clip", icon: "waveform.path.ecg") {
                            Task { await appState.extractAudioFromSelectedClip() }
                        }
                        dockButton("FX & SFX", icon: "slider.vertical.3") {
                            appState.activeSheet = .audioTools
                        }

                    case .text:
                        dockButton("Add Text", icon: "plus.bubble", tint: AuracutTheme.accentCyan) {
                            appState.addTextOverlay()
                        }
                        dockButton("Auto Captions", icon: "captions.bubble") {
                            appState.activeSheet = .captionLanguage
                        }
                        dockButton("Stickers", icon: "face.smiling") {
                            appState.activeSheet = .stickers
                        }
                        dockButton("Style", icon: "textformat.size") {
                            appState.activeSheet = .textEditor
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
        }
        .background(AuracutTheme.surface)
        .overlay(Rectangle().fill(AuracutTheme.border).frame(height: 1), alignment: .top)
    }

    private func dockButton(_ title: String, icon: String, tint: Color = .white, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(AuracutTheme.textSecondary)
            }
            .frame(minWidth: 52)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Voiceover Helper

    private func toggleVoiceoverRecording() {
        guard let project = appState.activeProject else { return }
        if audioEngine.isRecording {
            stopAndAttachVoiceover()
        } else {
            Task {
                do {
                    _ = try await audioEngine.startVoiceoverRecording(projectId: project.id)
                    HapticManager.shared.clipAction()
                } catch {
                    appState.showBanner(error.localizedDescription)
                }
            }
        }
    }

    private func stopAndAttachVoiceover() {
        guard let result = audioEngine.stopVoiceoverRecording() else { return }
        let clip = Clip(
            type: .audio,
            displayName: "Voiceover",
            mediaRelativePath: result.url.lastPathComponent,
            sourceDuration: result.duration,
            sourceStartTime: 0,
            sourceTrimDuration: result.duration,
            timelineStartTime: max(0.0, appState.currentTime - result.duration)
        )
        appState.mutateProject { proj in
            if let idx = proj.tracks.firstIndex(where: { $0.kind == .audio }) {
                proj.tracks[idx].clips.append(clip)
                appState.selectedTrackID = proj.tracks[idx].id
                appState.selectedClipID = clip.id
            }
        }
        HapticManager.shared.notifySuccess()
    }

    // MARK: - Tool Sheet Router

    @ViewBuilder
    private func toolSheetView(for sheet: EditorToolSheet) -> some View {
        switch sheet {
        case .speed:
            SpeedCurveEditorView()
        case .colorGrading:
            ColorGradingView()
        case .keyframes:
            KeyframeEditorView()
        case .textEditor:
            TextEditorSheet()
        case .filtersAndEffects:
            FiltersAndCutoutSheet()
        case .animations:
            AnimationPickerSheet()
        case .stickers:
            StickerPickerSheet()
        case .captionLanguage:
            CaptionLanguageSheet()
        case .audioTools:
            AudioToolsSheet(
                onImportSongFromPhotos: { showingSongFromPhotosPicker = true },
                onImportAudioFile: { showingAudioImporter = true }
            )
        case .canvasAspect:
            CanvasAspectSheet()
        case .transitions:
            TransitionPickerSheet()
        case .export:
            ExportSheetView()
        }
    }

    private func formatTimecode(_ seconds: Double) -> String {
        let clamped = max(0.0, seconds)
        let mins = Int(clamped) / 60
        let secs = Int(clamped) % 60
        let frames = Int((clamped.truncatingRemainder(dividingBy: 1.0)) * 30.0)
        return String(format: "%02d:%02d.%02d", mins, secs, frames)
    }

    private func loadTransferableMediaURL(from item: PhotosPickerItem) async throws -> URL? {
        if let movie = try? await item.loadTransferable(type: ImportedMovieTransferable.self) {
            return movie.url
        }
        if let data = try? await item.loadTransferable(type: Data.self) {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
            try data.write(to: tmp)
            return tmp
        }
        return nil
    }
}

private struct ImportedMovieTransferable: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let copy = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return Self(url: copy)
        }
    }
}
