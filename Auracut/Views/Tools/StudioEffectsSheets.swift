import SwiftUI

// MARK: - Filters (3D LUT), AI Cutout, Chroma Key, Masks & Blend Modes

public struct FiltersAndCutoutSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Int = 0 // 0=Filters, 1=Video FX, 2=Cutout, 3=Mask, 4=Blend
    @State private var selectedCategory: FilterCategory = .film

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                if let clip = appState.selectedClip {
                    ScrollView {
                        VStack(spacing: 16) {
                            Picker("Section", selection: $tab) {
                                Text("Filters").tag(0)
                                Text("FX").tag(1)
                                Text("Cutout").tag(2)
                                Text("Mask").tag(3)
                                Text("Blend").tag(4)
                            }
                            .pickerStyle(.segmented)

                            switch tab {
                            case 0: filtersSection(clip: clip)
                            case 1: videoFXSection(clip: clip)
                            case 2: cutoutSection(clip: clip)
                            case 3: maskSection(clip: clip)
                            default: blendSection(clip: clip)
                            }
                        }
                        .padding(16)
                    }
                } else {
                    Text("Select a video or overlay clip.")
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
            }
            .navigationTitle("Effects & Cutout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func videoFXSection(clip: Clip) -> some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                ForEach(VideoFXType.allCases) { fx in
                    let isSelected = clip.videoFX == fx
                    Button(fx.rawValue) {
                        appState.mutateSelectedClip { $0.videoFX = fx }
                        HapticManager.shared.snapTick()
                    }
                    .font(.caption.bold())
                    .foregroundStyle(isSelected ? .black : .white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(isSelected ? AuracutTheme.accentCyan : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? AuracutTheme.accentCyan : AuracutTheme.border))
                }
            }

            if clip.videoFX != .none {
                VStack(alignment: .leading) {
                    Text("FX Intensity (\(Int(clip.videoFXIntensity * 100))%)")
                        .font(.caption.bold())
                    Slider(value: Binding(
                        get: { clip.videoFXIntensity },
                        set: { val in appState.mutateSelectedClipVisual { $0.videoFXIntensity = val } }
                    ), in: 0.05...1.0)
                    .tint(AuracutTheme.accentCyan)
                }
                .padding(12)
                .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func filtersSection(clip: Clip) -> some View {
        VStack(spacing: 14) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FilterCategory.allCases) { cat in
                        Button(cat.rawValue) { selectedCategory = cat }
                            .font(.caption.bold())
                            .foregroundStyle(selectedCategory == cat ? .black : .white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(selectedCategory == cat ? AuracutTheme.accentCyan : AuracutTheme.surface, in: Capsule())
                    }
                }
            }

            let presets = FilterPreset.builtInPresets.filter { $0.category == selectedCategory }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                Button("Original") {
                    appState.mutateSelectedClip { $0.filterPresetId = nil }
                }
                .font(.caption.bold())
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(clip.filterPresetId == nil ? AuracutTheme.accentCyan.opacity(0.25) : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(clip.filterPresetId == nil ? AuracutTheme.accentCyan : AuracutTheme.border))

                ForEach(presets) { preset in
                    let isSelected = clip.filterPresetId == preset.id
                    Button(preset.name) {
                        appState.mutateSelectedClip { $0.filterPresetId = preset.id }
                        HapticManager.shared.selectionChanged()
                    }
                    .font(.caption.bold())
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(isSelected ? AuracutTheme.accentCyan.opacity(0.25) : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(isSelected ? AuracutTheme.accentCyan : AuracutTheme.border))
                }
            }

            if clip.filterPresetId != nil {
                VStack(alignment: .leading) {
                    Text("Filter Intensity (\(Int(clip.filterIntensity * 100))%)")
                        .font(.caption.bold())
                    Slider(value: Binding(
                        get: { clip.filterIntensity },
                        set: { val in appState.mutateSelectedClipVisual { $0.filterIntensity = val } }
                    ), in: 0...1)
                    .tint(AuracutTheme.accentCyan)
                }
                .padding(12)
                .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func cutoutSection(clip: Clip) -> some View {
        VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Toggle("AI Background Removal (Vision)", isOn: Binding(
                    get: { clip.aiBackgroundRemoval },
                    set: { val in appState.mutateSelectedClip { $0.aiBackgroundRemoval = val } }
                ))
                .tint(AuracutTheme.accentCyan)
                Text("Uses Apple Vision Person Segmentation with zero green screen required.")
                    .font(.caption2)
                    .foregroundStyle(AuracutTheme.textSecondary)
            }
            .padding(14)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))

            VStack(alignment: .leading, spacing: 10) {
                Toggle("Chroma Key (Metal)", isOn: Binding(
                    get: { clip.chromaKey.enabled },
                    set: { val in appState.mutateSelectedClip { $0.chromaKey.enabled = val } }
                ))
                .tint(AuracutTheme.accentCyan)

                if clip.chromaKey.enabled {
                    ColorPicker("Key Color", selection: Binding(
                        get: {
                            Color(.sRGB, red: Double(clip.chromaKey.keyColorRed), green: Double(clip.chromaKey.keyColorGreen), blue: Double(clip.chromaKey.keyColorBlue), opacity: 1)
                        },
                        set: { color in
                            let c = color.codableColor
                            appState.mutateSelectedClip(recordUndo: false) {
                                $0.chromaKey.keyColorRed = Float(c.red)
                                $0.chromaKey.keyColorGreen = Float(c.green)
                                $0.chromaKey.keyColorBlue = Float(c.blue)
                            }
                        }
                    ))
                    Text("Intensity (\(Int(clip.chromaKey.intensity * 100))%)").font(.caption)
                    Slider(value: Binding(
                        get: { Double(clip.chromaKey.intensity) },
                        set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.chromaKey.intensity = Float(v) } }
                    ), in: 0.05...1.0).tint(AuracutTheme.accentCyan)

                    Text("Shadow Tolerance (\(Int(clip.chromaKey.shadowTolerance * 100))%)").font(.caption)
                    Slider(value: Binding(
                        get: { Double(clip.chromaKey.shadowTolerance) },
                        set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.chromaKey.shadowTolerance = Float(v) } }
                    ), in: 0.0...1.0).tint(AuracutTheme.accentCyan)
                }
            }
            .padding(14)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func maskSection(clip: Clip) -> some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 8)], spacing: 8) {
                ForEach(MaskShape.allCases) { shape in
                    Button(shape.displayName) {
                        appState.mutateSelectedClip { $0.mask.shape = shape }
                    }
                    .font(.caption.bold())
                    .foregroundStyle(clip.mask.shape == shape ? .black : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(clip.mask.shape == shape ? AuracutTheme.accentCyan : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            if clip.mask.shape != .none {
                VStack(spacing: 10) {
                    HStack {
                        Text("Feather").font(.caption.bold())
                        Slider(value: Binding(
                            get: { clip.mask.feather },
                            set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.mask.feather = v } }
                        ), in: 0.0...0.4).tint(AuracutTheme.accentCyan)
                    }
                    HStack {
                        Text("Size").font(.caption.bold())
                        Slider(value: Binding(
                            get: { clip.mask.radiusX },
                            set: { v in
                                appState.mutateSelectedClip(recordUndo: false) {
                                    $0.mask.radiusX = v
                                    $0.mask.radiusY = v
                                }
                            }
                        ), in: 0.1...0.8).tint(AuracutTheme.accentCyan)
                    }
                    Toggle("Invert Mask", isOn: Binding(
                        get: { clip.mask.inverted },
                        set: { v in appState.mutateSelectedClip { $0.mask.inverted = v } }
                    ))
                    .tint(AuracutTheme.accentCyan)
                }
                .padding(14)
                .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private func blendSection(clip: Clip) -> some View {
        VStack(spacing: 14) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 8)], spacing: 8) {
                ForEach(BlendModeOption.allCases) { mode in
                    Button(mode.displayName) {
                        appState.mutateSelectedClip { $0.blendMode = mode }
                    }
                    .font(.caption.bold())
                    .foregroundStyle(clip.blendMode == mode ? .black : .white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(clip.blendMode == mode ? AuracutTheme.accentCyan : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                }
            }

            VStack(alignment: .leading) {
                Text("Opacity (\(Int(clip.transform.opacity * 100))%)").font(.caption.bold())
                Slider(value: Binding(
                    get: { clip.transform.opacity },
                    set: { v in appState.mutateSelectedClipVisual { $0.transform.opacity = v } }
                ), in: 0...1).tint(AuracutTheme.accentCyan)
            }
            .padding(14)
            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }
    }
}

// MARK: - Audio Tools Sheet

public struct AudioToolsSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let onImportSongFromPhotos: () -> Void
    let onImportAudioFile: () -> Void

    public init(
        onImportSongFromPhotos: @escaping () -> Void,
        onImportAudioFile: @escaping () -> Void
    ) {
        self.onImportSongFromPhotos = onImportSongFromPhotos
        self.onImportAudioFile = onImportAudioFile
    }

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 14) {
                        // Primary CapCut-style action: Extract song from any video in Photos Library
                        Button {
                            dismiss()
                            onImportSongFromPhotos()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.system(size: 18, weight: .bold))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Choose Song from Photos / Video")
                                        .font(.subheadline.bold())
                                    Text("Pick any video from your Camera Roll to extract its music")
                                        .font(.caption2)
                                        .opacity(0.8)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.bold())
                            }
                            .foregroundStyle(.black)
                            .padding(14)
                            .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 14))
                        }

                        Button {
                            dismiss()
                            onImportAudioFile()
                        } label: {
                            Label("Import Audio File (MP3 / M4A / WAV)", systemImage: "folder.badge.plus")
                                .font(.subheadline.bold())
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AuracutTheme.surfaceElevated, in: RoundedRectangle(cornerRadius: 12))
                        }

                        // 1-Tap Auto Beat-Sync
                        Button {
                            appState.autoSyncClipsToBeats()
                            dismiss()
                        } label: {
                            Label("1-Tap Auto Beat-Sync Clips to Song", systemImage: "bolt.fill")
                                .font(.subheadline.bold())
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AuracutTheme.beatYellow, in: RoundedRectangle(cornerRadius: 12))
                        }

                        // Built-in SFX Library
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Built-In Sound Effects")
                                .font(.caption.bold())
                                .foregroundStyle(AuracutTheme.textSecondary)
                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                ForEach(AudioEngine.BuiltInSFX.allCases) { sfx in
                                    Button(sfx.rawValue) {
                                        addBuiltInSFX(sfx)
                                    }
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }

                        if let clip = appState.selectedClip {
                            VStack(spacing: 12) {
                                HStack {
                                    Text("Volume (\(Int(clip.volume * 100))%)").font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { clip.volume },
                                        set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.volume = v } }
                                    ), in: 0...2.0).tint(AuracutTheme.accentCyan)
                                }
                                HStack {
                                    Text("Fade In (\(String(format: "%.1fs", clip.fadeInDuration)))").font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { clip.fadeInDuration },
                                        set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.fadeInDuration = v } }
                                    ), in: 0...5.0).tint(AuracutTheme.accentCyan)
                                }
                                HStack {
                                    Text("Fade Out (\(String(format: "%.1fs", clip.fadeOutDuration)))").font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { clip.fadeOutDuration },
                                        set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.fadeOutDuration = v } }
                                    ), in: 0...5.0).tint(AuracutTheme.accentCyan)
                                }
                                Toggle("Noise Reduction / Voice Isolation", isOn: Binding(
                                    get: { clip.noiseReductionEnabled },
                                    set: { v in
                                        appState.mutateSelectedClip { $0.noiseReductionEnabled = v }
                                        Task { await appState.applyAudioEffectsToSelectedClip() }
                                    }
                                ))
                                .tint(AuracutTheme.accentCyan)

                                Toggle("Auto-Ducking (Lower Music on Voiceover)", isOn: Binding(
                                    get: { clip.autoDuckingEnabled },
                                    set: { v in appState.mutateSelectedClip { $0.autoDuckingEnabled = v } }
                                ))
                                .tint(AuracutTheme.accentCyan)

                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Voice Effects").font(.caption.bold())
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        HStack(spacing: 8) {
                                            ForEach(VoiceEffectPreset.allCases) { fx in
                                                Button(fx.rawValue) {
                                                    appState.mutateSelectedClip { $0.voiceEffect = fx }
                                                    Task { await appState.applyAudioEffectsToSelectedClip() }
                                                }
                                                .font(.caption.bold())
                                                .foregroundStyle(clip.voiceEffect == fx ? .black : .white)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 6)
                                                .background(clip.voiceEffect == fx ? AuracutTheme.accentCyan : AuracutTheme.surfaceElevated, in: Capsule())
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Audio & SFX")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func addBuiltInSFX(_ sfx: AudioEngine.BuiltInSFX) {
        guard let project = appState.activeProject else { return }
        if let (relPath, dur) = try? AudioEngine.shared.generateBuiltInSFX(sfx, projectId: project.id) {
            let clip = Clip(
                type: .audio,
                displayName: sfx.rawValue,
                mediaRelativePath: relPath,
                sourceDuration: dur,
                sourceStartTime: 0,
                sourceTrimDuration: dur,
                timelineStartTime: appState.currentTime
            )
            appState.mutateProject { proj in
                if let idx = proj.tracks.firstIndex(where: { $0.kind == .audio }) {
                    proj.tracks[idx].clips.append(clip)
                    appState.selectedClipID = clip.id
                }
            }
            HapticManager.shared.notifySuccess()
        }
    }
}

// MARK: - Canvas Aspect Ratio & Background Sheet

public struct CanvasAspectSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                if let project = appState.activeProject {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text("Aspect Ratio")
                                .font(.caption.bold())
                                .foregroundStyle(AuracutTheme.textSecondary)

                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                                ForEach(AspectRatioPreset.allCases) { preset in
                                    Button {
                                        appState.mutateProject { $0.aspectRatio = preset }
                                        HapticManager.shared.selectionChanged()
                                    } label: {
                                        VStack(spacing: 3) {
                                            Text(preset.rawValue).font(.subheadline.bold())
                                            Text(preset.subtitle).font(.caption2).foregroundStyle(AuracutTheme.textSecondary)
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 10)
                                        .background(project.aspectRatio == preset ? AuracutTheme.accentCyan.opacity(0.22) : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(project.aspectRatio == preset ? AuracutTheme.accentCyan : AuracutTheme.border))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            Text("Canvas Background")
                                .font(.caption.bold())
                                .foregroundStyle(AuracutTheme.textSecondary)

                            Picker("Background Style", selection: Binding(
                                get: { project.canvasBackground.style },
                                set: { style in appState.mutateProject { $0.canvasBackground.style = style } }
                            )) {
                                ForEach(CanvasBackgroundStyle.allCases) { s in
                                    Text(s.rawValue).tag(s)
                                }
                            }
                            .pickerStyle(.segmented)

                            if project.canvasBackground.style == .solidColor || project.canvasBackground.style == .gradient {
                                ColorPicker("Primary Color", selection: Binding(
                                    get: { Color(codable: project.canvasBackground.primaryColor) },
                                    set: { c in appState.mutateProject(recordUndo: false) { $0.canvasBackground.primaryColor = c.codableColor } }
                                ))
                            }
                            if project.canvasBackground.style == .gradient {
                                ColorPicker("Secondary Color", selection: Binding(
                                    get: { Color(codable: project.canvasBackground.secondaryColor) },
                                    set: { c in appState.mutateProject(recordUndo: false) { $0.canvasBackground.secondaryColor = c.codableColor } }
                                ))
                            }
                            if project.canvasBackground.style == .blurredVideo {
                                HStack {
                                    Text("Blur Radius").font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { project.canvasBackground.blurRadius },
                                        set: { v in appState.mutateProject(recordUndo: false) { $0.canvasBackground.blurRadius = v } }
                                    ), in: 5...60).tint(AuracutTheme.accentCyan)
                                }
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Canvas & Ratio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Metal Transition Picker Sheet

public struct TransitionPickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                if let clip = appState.selectedClip {
                    let current = clip.transitionOut ?? ClipTransition(type: .none, duration: 0.5)
                    VStack(spacing: 16) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                            ForEach(TransitionType.allCases) { type in
                                Button(type.displayName) {
                                    appState.mutateSelectedClip { target in
                                        target.transitionOut = type == .none ? nil : ClipTransition(type: type, duration: current.duration)
                                    }
                                    HapticManager.shared.snapTick()
                                }
                                .font(.caption.bold())
                                .foregroundStyle(current.type == type ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(current.type == type ? AuracutTheme.accentCyan : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                        }

                        if current.type != .none {
                            VStack(alignment: .leading) {
                                Text(String(format: "Duration: %.1fs", current.duration))
                                    .font(.caption.bold())
                                Slider(value: Binding(
                                    get: { current.duration },
                                    set: { val in
                                        appState.mutateSelectedClip(recordUndo: false) {
                                            $0.transitionOut = ClipTransition(type: current.type, duration: val)
                                        }
                                    }
                                ), in: 0.1...3.0)
                                .tint(AuracutTheme.accentCyan)
                            }
                            .padding(14)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                        }

                        Spacer()
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Metal Transitions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Clip Animations Sheet (In / Out)

public struct AnimationPickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var isOutTab: Bool = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                if let clip = appState.selectedClip {
                    VStack(spacing: 16) {
                        Picker("Phase", selection: $isOutTab) {
                            Text("In Animation").tag(false)
                            Text("Out Animation").tag(true)
                        }
                        .pickerStyle(.segmented)

                        let current = isOutTab ? clip.animationOut : clip.animationIn
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 10) {
                            ForEach(ClipAnimationPreset.allCases) { anim in
                                Button(anim.rawValue) {
                                    appState.mutateSelectedClip { target in
                                        if isOutTab {
                                            target.animationOut = anim
                                        } else {
                                            target.animationIn = anim
                                        }
                                    }
                                    HapticManager.shared.snapTick()
                                }
                                .font(.caption.bold())
                                .foregroundStyle(current == anim ? .black : .white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(current == anim ? AuracutTheme.accentCyan : AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                        }

                        VStack(alignment: .leading) {
                            Text(String(format: "Duration: %.2fs", clip.animationDuration))
                                .font(.caption.bold())
                            Slider(value: Binding(
                                get: { clip.animationDuration },
                                set: { v in appState.mutateSelectedClip(recordUndo: false) { $0.animationDuration = v } }
                            ), in: 0.15...2.0)
                            .tint(AuracutTheme.accentCyan)
                        }
                        .padding(14)
                        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))

                        Spacer()
                    }
                    .padding(16)
                } else {
                    Text("Select a video, photo, or sticker clip.")
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
            }
            .navigationTitle("Clip Animations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Sticker & Face-Tracking Picker Sheet

public struct StickerPickerSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @State private var faceTracked: Bool = true

    private let stickers = [
        "🔥", "✨", "😎", "❤️", "🎬", "⚡", "👑", "💯",
        "🎉", "😂", "🤩", "🫶", "🚀", "💎", "🎵", "🌟",
        "🕶️", "🐱", "🦋", "🌈", "💥", "📸", "🎧", "🏆"
    ]

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                VStack(spacing: 14) {
                    Toggle("Auto Face-Tracking (Apple Vision)", isOn: $faceTracked)
                        .tint(AuracutTheme.accentCyan)
                        .padding(12)
                        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))

                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 12)], spacing: 12) {
                            ForEach(stickers, id: \.self) { emoji in
                                Button {
                                    appState.addStickerClip(emoji: emoji, faceTracked: faceTracked)
                                    dismiss()
                                } label: {
                                    Text(emoji)
                                        .font(.system(size: 36))
                                        .frame(width: 64, height: 64)
                                        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Stickers & Face Track")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Auto-Captions Language Selector (Including Khmer)

public struct CaptionLanguageSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 10) {
                        Text("Choose speech language for Word-by-Word Karaoke Auto-Captions:")
                            .font(.caption)
                            .foregroundStyle(AuracutTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 4)

                        ForEach(CaptionLanguage.allCases) { lang in
                            Button {
                                dismiss()
                                Task { await appState.runAutoCaptions(language: lang) }
                            } label: {
                                HStack {
                                    Text(lang.displayName)
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.white)
                                    Spacer()
                                    if appState.captionLanguage == lang {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(AuracutTheme.accentCyan)
                                    }
                                }
                                .padding(14)
                                .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Auto-Captions Language")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - CapCut Crop & Transform Live Editor

public struct CropEditorSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        ZStack {
            AuracutTheme.background.ignoresSafeArea()
            if let clip = appState.selectedClip {
                ScrollView {
                    VStack(spacing: 14) {
                        // Quick Aspect Crop Presets
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                cropPresetButton("Original", crop: .none)
                                cropPresetButton("1:1 Square", crop: ClipCropRect(left: 0.12, right: 0.12, top: 0.12, bottom: 0.12))
                                cropPresetButton("Zoom 1.2x", crop: ClipCropRect(left: 0.08, right: 0.08, top: 0.08, bottom: 0.08))
                                cropPresetButton("Cinema 2.35", crop: ClipCropRect(left: 0.0, right: 0.0, top: 0.18, bottom: 0.18))
                                cropPresetButton("Vertical Cut", crop: ClipCropRect(left: 0.22, right: 0.22, top: 0.0, bottom: 0.0))
                            }
                        }

                        // Quick Flip & Rotate Row
                        HStack(spacing: 10) {
                            Button {
                                appState.flipSelectedClipHorizontal()
                            } label: {
                                Label("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                            Button {
                                appState.flipSelectedClipVertical()
                            } label: {
                                Label("Flip V", systemImage: "arrow.up.and.down.righttriangle.up.righttriangle.down")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                            Button {
                                appState.rotateSelectedClip90()
                            } label: {
                                Label("90°", systemImage: "rotate.right")
                                    .font(.caption.bold())
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                            Button {
                                appState.mutateSelectedClipVisual {
                                    $0.crop = .none
                                    $0.transform.rotation = 0
                                    $0.transform.flipHorizontal = false
                                    $0.transform.flipVertical = false
                                }
                                HapticManager.shared.clipAction()
                            } label: {
                                Text("Reset")
                                    .font(.caption.bold())
                                    .foregroundStyle(AuracutTheme.accentCoral)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                            }
                        }

                        // Edge Crop Sliders (Zero-rebuild live preview!)
                        VStack(spacing: 10) {
                            cropSlider("Top", value: clip.crop.top) { v in
                                appState.mutateSelectedClipVisual { $0.crop.top = v }
                            }
                            cropSlider("Bottom", value: clip.crop.bottom) { v in
                                appState.mutateSelectedClipVisual { $0.crop.bottom = v }
                            }
                            cropSlider("Left", value: clip.crop.left) { v in
                                appState.mutateSelectedClipVisual { $0.crop.left = v }
                            }
                            cropSlider("Right", value: clip.crop.right) { v in
                                appState.mutateSelectedClipVisual { $0.crop.right = v }
                            }
                            HStack {
                                Text("Straighten (\(Int(clip.transform.rotation))°)")
                                    .font(.caption.bold())
                                    .frame(width: 110, alignment: .leading)
                                Slider(value: Binding(
                                    get: { clip.transform.rotation },
                                    set: { v in appState.mutateSelectedClipVisual { $0.transform.rotation = v } }
                                ), in: -45...45)
                                .tint(AuracutTheme.accentCyan)
                            }
                        }
                        .padding(14)
                        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .padding(14)
                }
            } else {
                Text("Select a video or photo clip to crop.")
                    .foregroundStyle(AuracutTheme.textSecondary)
            }
        }
    }

    private func cropPresetButton(_ title: String, crop: ClipCropRect) -> some View {
        Button(title) {
            appState.mutateSelectedClipVisual { $0.crop = crop }
            HapticManager.shared.snapTick()
        }
        .font(.caption.bold())
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AuracutTheme.surfaceElevated, in: Capsule())
    }

    private func cropSlider(_ label: String, value: Double, onChange: @escaping (Double) -> Void) -> some View {
        HStack {
            Text(label)
                .font(.caption.bold())
                .frame(width: 60, alignment: .leading)
            Slider(value: Binding(get: { value }, set: onChange), in: 0...0.45)
                .tint(AuracutTheme.accentCyan)
            Text("\(Int(value * 100))%")
                .font(.caption.monospaced())
                .foregroundStyle(AuracutTheme.accentCyan)
                .frame(width: 38, alignment: .trailing)
        }
    }
}
