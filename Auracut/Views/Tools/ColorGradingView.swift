import SwiftUI

public struct ColorGradingView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                if let clip = appState.selectedClip {
                    ScrollView {
                        VStack(spacing: 14) {
                            // 1-Tap Magic Auto-Enhance (CapCut Auto Adjust)
                            Button {
                                appState.autoEnhanceSelectedClipColor()
                            } label: {
                                Label("1-Tap Magic Auto-Enhance", systemImage: "wand.and.stars")
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.black)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 13)
                                    .background(AuracutTheme.accentCyan, in: RoundedRectangle(cornerRadius: 12))
                            }

                            gradingSlider("Brightness", value: clip.colorGrading.brightness, range: -1.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.brightness = val }
                            }
                            gradingSlider("Contrast", value: clip.colorGrading.contrast, range: 0.0...2.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.contrast = val }
                            }
                            gradingSlider("Saturation", value: clip.colorGrading.saturation, range: 0.0...2.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.saturation = val }
                            }
                            gradingSlider("Exposure", value: clip.colorGrading.exposure, range: -2.0...2.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.exposure = val }
                            }
                            gradingSlider("Sharpen", value: clip.colorGrading.sharpen, range: 0.0...2.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.sharpen = val }
                            }
                            gradingSlider("Highlights", value: clip.colorGrading.highlights, range: -1.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.highlights = val }
                            }
                            gradingSlider("Shadows", value: clip.colorGrading.shadows, range: -1.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.shadows = val }
                            }
                            gradingSlider("Temperature", value: clip.colorGrading.temperature, range: -1.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.temperature = val }
                            }
                            gradingSlider("Tint", value: clip.colorGrading.tint, range: -1.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.tint = val }
                            }
                            gradingSlider("Vignette", value: clip.colorGrading.vignette, range: 0.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.vignette = val }
                            }
                            gradingSlider("Film Grain", value: clip.colorGrading.grain, range: 0.0...1.0) { val in
                                appState.mutateSelectedClip(recordUndo: false) { $0.colorGrading.grain = val }
                            }
                        }
                        .padding(16)
                    }
                } else {
                    Text("Select a video clip or adjustment layer.")
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
            }
            .navigationTitle("Color Grading")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") {
                        appState.mutateSelectedClip { $0.colorGrading = .neutral }
                        HapticManager.shared.clipAction()
                    }
                    .foregroundStyle(AuracutTheme.accentCoral)
                }
                ToolbarItem(placement: .principal) {
                    Button {
                        appState.toggleBeforeAfterCompare()
                    } label: {
                        Label(appState.isComparingOriginal ? "Original" : "Compare", systemImage: appState.isComparingOriginal ? "eye.slash" : "eye")
                            .font(.caption.bold())
                            .foregroundStyle(appState.isComparingOriginal ? AuracutTheme.beatYellow : AuracutTheme.accentCyan)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func gradingSlider(
        _ title: String,
        value: Double,
        range: ClosedRange<Double>,
        onChange: @escaping (Double) -> Void
    ) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title)
                    .font(.caption.bold())
                    .foregroundStyle(AuracutTheme.textPrimary)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(AuracutTheme.accentCyan)
            }
            Slider(value: Binding(get: { value }, set: onChange), in: range)
                .tint(AuracutTheme.accentCyan)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}
