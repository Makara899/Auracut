import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

private enum DockCategory: Equatable {
    case root
    case edit
    case audio
    case text
}

private enum InlineQuickSlider: Equatable {
    case volume
    case opacity
}

/// Main CapCut-style NLE studio workspace with:
/// - Balanced ~47% responsive video preview display (adjustable via smooth drag handle)
/// - Auto-Context Smart Bottom Dock (instantly shows the right tools when you tap any clip)
/// - Quick inline Volume & Opacity sliders without leaving the preview
/// - Multi-Select Import, Song from Photos Video, Replace Clip & smooth spring animations
public struct EditorMainView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var audioEngine = AudioEngine.shared

    @State private var dockCategory: DockCategory = .root
    @State private var activeInlineSlider: InlineQuickSlider?
    /// Golden-ratio preview share of available editor height (0.47 default: clear & comfortable, not too small or too big)
    @State private var previewHeightRatio: CGFloat = 0.47
    @State private var dragStartRatio: CGFloat?

    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var selectedSongVideoItem: PhotosPickerItem?
    @State private var selectedReplaceItem: PhotosPickerItem?

    @State private var importAsOverlay: Bool = false
    @State private var showingMediaPicker: Bool = false
    @State private var showingSongFromPhotosPicker: Bool = false
    @State private var showingReplacePicker: Bool = false
    @State private var showingAudioImporter: Bool = false

    public init() {}

    public var body: some View {
        GeometryReader { screenGeo in
            let totalH = max(500, screenGeo.size.height)
            let previewH = appState.isFullscreenPreview
                ? max(300, totalH - 64)
                : min(max(totalH * previewHeightRatio, 260), totalH * 0.62)

            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                VStack(spacing: 0) {
                    if !appState.isFullscreenPreview {
                        topStudioBar
                    }

                    // Comfortable, crystal-clear Video Preview Canvas
                    VideoPreviewCanvas(onTapEmptyImport: {
                        importAsOverlay = false
                        showingMediaPicker = true
                    })
                    .frame(maxWidth: .infinity)
                    .frame(height: previewH)

                    // Playback Transport Bar + Draggable Split Handle
                    playbackTransportBar(totalHeight: totalH)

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
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        // Quick Inline Volume / Opacity Slider Bar (CapCut-style)
                        if let slider = activeInlineSlider, let clip = appState.selectedClip {
                            inlineSliderBar(slider: slider, clip: clip)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }

                        // Smart Auto-Context CapCut Bottom Tool Dock
                        bottomToolDock
                    }
                }

                // Status toast banner
                if let banner = appState.statusBanner {
                    VStack {
                        Text(banner)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(Capsule().stroke(AuracutTheme.accentCyan.opacity(0.65), lineWidth: 1))
                            .shadow(color: .black.opacity(0.35), radius: 8)
                            .padding(.top, 56)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // Busy progress overlay
                if appState.isBusy {
                    ZStack {
                        Color.black.opacity(0.55).ignoresSafeArea()
                        VStack(spacing: 14) {
                            ProgressView()
                                .tint(AuracutTheme.accentCyan)
                                .scaleEffect(1.3)
                            Text(appState.busyMessage)
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                        }
                        .padding(26)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
            }
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: dockCategory)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: activeInlineSlider)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: appState.isFullscreenPreview)
            .animation(.easeInOut(duration: 0.2), value: appState.statusBanner)
        }
        // Smart CapCut auto-switching dock when user taps a clip on the timeline!
        .onChange(of: appState.selectedClipID) { _, newClipID in
            activeInlineSlider = nil
            guard newClipID != nil, let clip = appState.selectedClip else {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                    dockCategory = .root
                }
                return
            }
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                switch clip.type {
                case .video, .image, .adjustment:
                    dockCategory = .edit
                case .audio:
                    dockCategory = .audio
                case .text, .sticker:
                    dockCategory = .text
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
        // Replace Clip Media Picker
        .photosPicker(isPresented: $showingReplacePicker, selection: $selectedReplaceItem, matching: .any(of: [.videos, .images]))
        .onChange(of: selectedReplaceItem) { _, newItem in
            guard let newItem else { return }
            Task {
                if let url = try? await loadTransferableMediaURL(from: newItem) {
                    await appState.replaceSelectedClipMedia(with: url)
                }
                selectedReplaceItem = nil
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
                    .frame(width: 36, height: 36)
                    .background(AuracutTheme.surface, in: Circle())
            }

            Button {
                appState.activeSheet = .canvasAspect
            } label: {
                HStack(spacing: 5) {
                    Text(appState.activeProject?.aspectRatio.rawValue ?? "9:16")
                        .font(.system(size: 13, weight: .bold))
                    Text("\(appState.activeProject?.frameRate ?? 30)fps")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AuracutTheme.accentCyan)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AuracutTheme.surface, in: Capsule())
            }

            Spacer()

            HStack(spacing: 16) {
                Button { appState.undo() } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(appState.canUndo ? .white : AuracutTheme.textMuted)
                }
                .disabled(!appState.canUndo)

                Button { appState.redo() } label: {
                    Image(systemName: "arrow.uturn.forward")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(appState.canRedo ? .white : AuracutTheme.textMuted)
                }
                .disabled(!appState.canRedo)
            }

            Button {
                appState.pause()
                appState.activeSheet = .export
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.to.line")
                        .font(.system(size: 12, weight: .heavy))
                    Text("Export")
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 15)
                .padding(.vertical, 8)
                .background(AuracutTheme.accentCyan, in: Capsule())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(AuracutTheme.background)
    }

    // MARK: - Playback Transport Bar + Draggable Preview Resizer

    private func playbackTransportBar(totalHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            if !appState.isFullscreenPreview {
                // Sleek draggable pill so user can smoothly resize preview display anytime
                Capsule()
                    .fill(Color.white.opacity(0.22))
                    .frame(width: 38, height: 4)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { value in
                                if dragStartRatio == nil { dragStartRatio = previewHeightRatio }
                                let deltaRatio = value.translation.height / max(400, totalHeight)
                                previewHeightRatio = min(max((dragStartRatio ?? 0.47) + deltaRatio, 0.34), 0.62)
                            }
                            .onEnded { _ in
                                dragStartRatio = nil
                                HapticManager.shared.snapTick()
                            }
                    )
            }

            HStack {
                HStack(spacing: 6) {
                    Text(formatTimecode(appState.currentTime))
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                    Text("/ \(formatTimecode(appState.activeProject?.duration ?? 0))")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundStyle(AuracutTheme.textSecondary)
                }

                Spacer()

                Button {
                    appState.togglePlayPause()
                    HapticManager.shared.selectionChanged()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.12))
                            .frame(width: 40, height: 40)
                        Image(systemName: appState.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }

                Spacer()

                HStack(spacing: 16) {
                    Button {
                        appState.toggleBeforeAfterCompare()
                    } label: {
                        Image(systemName: appState.isComparingOriginal ? "eye.slash.fill" : "eye")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(appState.isComparingOriginal ? AuracutTheme.beatYellow : .white)
                    }

                    Button {
                        appState.splitSelectedClipAtPlayhead()
                    } label: {
                        Image(systemName: "scissors")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(AuracutTheme.accentCyan)
                    }

                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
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
            .padding(.bottom, 7)
        }
        .background(AuracutTheme.surface)
        .overlay(Rectangle().fill(AuracutTheme.border).frame(height: 1), alignment: .bottom)
    }

    // MARK: - Inline CapCut Quick Slider (Volume / Opacity)

    private func inlineSliderBar(slider: InlineQuickSlider, clip: Clip) -> some View {
        HStack(spacing: 12) {
            Image(systemName: slider == .volume ? "speaker.wave.2.fill" : "circle.lefthalf.filled")
                .foregroundStyle(AuracutTheme.accentCyan)

            Text(slider == .volume ? "Volume" : "Opacity")
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 54, alignment: .leading)

            if slider == .volume {
                Slider(value: Binding(
                    get: { clip.volume },
                    set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.volume = v } }
                ), in: 0...2.0)
                .tint(AuracutTheme.accentCyan)
                Text("\(Int(clip.volume * 100))%")
                    .font(.caption.bold().monospaced())
                    .foregroundStyle(AuracutTheme.accentCyan)
                    .frame(width: 44, alignment: .trailing)
            } else {
                Slider(value: Binding(
                    get: { clip.transform.opacity },
                    set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.transform.opacity = v } }
                ), in: 0...1.0)
                .tint(AuracutTheme.accentCyan)
                Text("\(Int(clip.transform.opacity * 100))%")
                    .font(.caption.bold().monospaced())
                    .foregroundStyle(AuracutTheme.accentCyan)
                    .frame(width: 44, alignment: .trailing)
            }

            Button {
                activeInlineSlider = nil
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(AuracutTheme.accentCyan)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(AuracutTheme.surfaceElevated)
        .overlay(Rectangle().fill(AuracutTheme.border).frame(height: 1), alignment: .top)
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

    // MARK: - Smart Auto-Context CapCut Bottom Tool Dock

    private var bottomToolDock: some View {
        HStack(spacing: 0) {
            if dockCategory != .root {
                Button {
                    activeInlineSlider = nil
                    appState.deselectClip()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        dockCategory = .root
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 52)
                        .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                }
                .padding(.leading, 10)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    switch dockCategory {
                    case .root:
                        dockButton("Edit", icon: "scissors") {
                            dockCategory = .edit
                        }
                        dockButton("Audio", icon: "music.note", tint: AuracutTheme.accentCyan) {
                            dockCategory = .audio
                        }
                        dockButton("Text", icon: "textformat") {
                            dockCategory = .text
                        }
                        dockButton("Stickers", icon: "face.smiling") {
                            appState.activeSheet = .stickers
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
                        dockButton("Speed", icon: "gauge.with.dots.needle.67percent") {
                            appState.activeSheet = .speed
                        }
                        dockButton("Animate", icon: "sparkles") {
                            appState.activeSheet = .animations
                        }
                        dockButton("Volume", icon: "speaker.wave.2", tint: activeInlineSlider == .volume ? AuracutTheme.accentCyan : .white) {
                            activeInlineSlider = (activeInlineSlider == .volume) ? nil : .volume
                        }
                        dockButton("Opacity", icon: "circle.lefthalf.filled", tint: activeInlineSlider == .opacity ? AuracutTheme.accentCyan : .white) {
                            activeInlineSlider = (activeInlineSlider == .opacity) ? nil : .opacity
                        }
                        dockButton("FX / Cutout", icon: "wand.and.stars") {
                            appState.activeSheet = .filtersAndEffects
                        }
                        dockButton("Color", icon: "slider.horizontal.3") {
                            appState.activeSheet = .colorGrading
                        }
                        dockButton("Replace", icon: "arrow.triangle.2.circlepath") {
                            showingReplacePicker = true
                        }
                        dockButton("Keyframes", icon: "diamond") {
                            appState.activeSheet = .keyframes
                        }
                        dockButton("Flip", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                            appState.flipSelectedClipHorizontal()
                        }
                        dockButton("Rotate", icon: "rotate.right") {
                            appState.rotateSelectedClip90()
                        }
                        dockButton("Move ◀", icon: "arrow.left.square") {
                            appState.reorderSelectedClip(direction: -1)
                        }
                        dockButton("Move ▶", icon: "arrow.right.square") {
                            appState.reorderSelectedClip(direction: 1)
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
                        dockButton("Volume", icon: "speaker.wave.2", tint: activeInlineSlider == .volume ? AuracutTheme.accentCyan : .white) {
                            activeInlineSlider = (activeInlineSlider == .volume) ? nil : .volume
                        }
                        dockButton("Music File", icon: "folder.badge.plus") {
                            showingAudioImporter = true
                        }
                        dockButton("Voiceover", icon: "mic.fill", tint: audioEngine.isRecording ? AuracutTheme.accentCoral : .white) {
                            toggleVoiceoverRecording()
                        }
                        dockButton("FX & Fade", icon: "slider.vertical.3") {
                            appState.activeSheet = .audioTools
                        }
                        dockButton("Split", icon: "scissors") {
                            appState.splitSelectedClipAtPlayhead()
                        }
                        dockButton("Extract", icon: "waveform.path.ecg") {
                            Task { await appState.extractAudioFromSelectedClip() }
                        }
                        dockButton("Delete", icon: "trash", tint: AuracutTheme.accentCoral) {
                            appState.deleteSelectedClip()
                        }

                    case .text:
                        dockButton("Add Text", icon: "plus.bubble", tint: AuracutTheme.accentCyan) {
                            appState.addTextOverlay()
                        }
                        dockButton("Auto Captions", icon: "captions.bubble", tint: AuracutTheme.beatYellow) {
                            appState.activeSheet = .captionLanguage
                        }
                        dockButton("Stickers", icon: "face.smiling") {
                            appState.activeSheet = .stickers
                        }
                        dockButton("Style", icon: "textformat.size") {
                            appState.activeSheet = .textEditor
                        }
                        dockButton("Animate", icon: "sparkles") {
                            appState.activeSheet = .animations
                        }
                        dockButton("Duplicate", icon: "plus.square.on.square") {
                            appState.duplicateSelectedClip()
                        }
                        dockButton("Delete", icon: "trash", tint: AuracutTheme.accentCoral) {
                            appState.deleteSelectedClip()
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
        Button {
            HapticManager.shared.selectionChanged()
            action()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AuracutTheme.textSecondary)
            }
            .frame(minWidth: 54, minHeight: 46)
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
