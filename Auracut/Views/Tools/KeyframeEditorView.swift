import SwiftUI

public struct KeyframeEditorView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var selectedProperty: KeyframeProperty = .scale
    @State private var selectedCurve: InterpolationCurve = .easeInOut
    @State private var sliderValue: Double = 1.0

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                if let clip = appState.selectedClip {
                    let localTime = max(0.0, min(clip.timelineDuration, appState.currentTime - clip.timelineStartTime))

                    ScrollView {
                        VStack(spacing: 16) {
                            // Property selector pills
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    ForEach(KeyframeProperty.allCases) { prop in
                                        Button {
                                            selectedProperty = prop
                                            syncSlider(for: clip, localTime: localTime)
                                        } label: {
                                            Label(prop.displayName, systemImage: prop.systemImage)
                                                .font(.caption.bold())
                                                .foregroundStyle(selectedProperty == prop ? .black : .white)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 8)
                                                .background(
                                                    selectedProperty == prop ? AuracutTheme.accentCyan : AuracutTheme.surface,
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }

                            // Value & Curve Editor
                            VStack(spacing: 12) {
                                HStack {
                                    Text(String(format: "At %.2fs", localTime))
                                        .font(.caption.monospaced())
                                        .foregroundStyle(AuracutTheme.textSecondary)
                                    Spacer()
                                    Text(String(format: "%.2f", sliderValue))
                                        .font(.subheadline.bold().monospaced())
                                        .foregroundStyle(AuracutTheme.accentCyan)
                                }

                                Slider(value: $sliderValue, in: selectedProperty.valueRange)
                                    .tint(AuracutTheme.accentCyan)

                                HStack {
                                    Text("Interpolation")
                                        .font(.caption.bold())
                                        .foregroundStyle(AuracutTheme.textSecondary)
                                    Spacer()
                                    Picker("Curve", selection: $selectedCurve) {
                                        ForEach(InterpolationCurve.allCases) { curve in
                                            Text(curve.displayName).tag(curve)
                                        }
                                    }
                                    .pickerStyle(.menu)
                                }

                                Button {
                                    appState.toggleKeyframe(for: selectedProperty, value: sliderValue, curve: selectedCurve)
                                } label: {
                                    Label("Add / Toggle Diamond Keyframe", systemImage: "diamond.fill")
                                        .font(.subheadline.bold())
                                        .foregroundStyle(.black)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 12)
                                        .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 12))
                                }
                            }
                            .padding(14)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))

                            // Keyframe List for selected property
                            let matching = clip.keyframes
                                .filter { $0.property == selectedProperty }
                                .sorted { $0.timeOffset < $1.timeOffset }

                            VStack(alignment: .leading, spacing: 8) {
                                Text("Keyframes (\(matching.count))")
                                    .font(.caption.bold())
                                    .foregroundStyle(AuracutTheme.textSecondary)

                                if matching.isEmpty {
                                    Text("No keyframes on \(selectedProperty.displayName) yet.")
                                        .font(.caption)
                                        .foregroundStyle(AuracutTheme.textMuted)
                                        .padding(.vertical, 8)
                                } else {
                                    ForEach(matching) { kf in
                                        HStack {
                                            Image(systemName: "diamond.fill")
                                                .foregroundStyle(AuracutTheme.accentCyan)
                                                .font(.caption)
                                            Text(String(format: "%.2fs", kf.timeOffset))
                                                .font(.caption.monospaced())
                                            Text("→ \(kf.value, specifier: "%.2f")")
                                                .font(.caption.bold())
                                            Spacer()
                                            Text(kf.curve.displayName)
                                                .font(.caption2)
                                                .foregroundStyle(AuracutTheme.textSecondary)
                                            Button {
                                                appState.mutateSelectedClip { target in
                                                    target.keyframes.removeAll { $0.id == kf.id }
                                                }
                                            } label: {
                                                Image(systemName: "trash")
                                                    .font(.caption)
                                                    .foregroundStyle(AuracutTheme.accentCoral)
                                            }
                                        }
                                        .padding(10)
                                        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                    .onAppear {
                        syncSlider(for: clip, localTime: localTime)
                    }
                } else {
                    Text("Select a clip to animate keyframes.")
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
            }
            .navigationTitle("Keyframe Engine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func syncSlider(for clip: Clip, localTime: Double) {
        let fallback: Double
        switch selectedProperty {
        case .positionX: fallback = clip.transform.positionX
        case .positionY: fallback = clip.transform.positionY
        case .scale: fallback = clip.transform.scale
        case .rotation: fallback = clip.transform.rotation
        case .opacity: fallback = clip.transform.opacity
        case .volume: fallback = clip.volume
        }
        sliderValue = KeyframeEvaluator.value(for: selectedProperty, at: localTime, keyframes: clip.keyframes, fallback: fallback)
    }
}
