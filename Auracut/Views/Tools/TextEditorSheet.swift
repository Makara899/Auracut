import SwiftUI

public struct TextEditorSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    private let availableFonts = [
        "AvenirNext-Heavy",
        "KhmerSangamMN",
        "AvenirNext-Bold",
        "HelveticaNeue-CondensedBlack",
        "Futura-Bold",
        "Georgia-Bold",
        "Menlo-Bold"
    ]

    public init() {}

    public var body: some View {
        NavigationStack {
            ZStack {
                AuracutTheme.background.ignoresSafeArea()

                if let clip = appState.selectedClip, let style = clip.textStyle {
                    ScrollView {
                        VStack(spacing: 16) {
                            TextField("Enter caption or title...", text: Binding(
                                get: { style.text },
                                set: { val in
                                    appState.mutateSelectedClip(recordUndo: false) {
                                        $0.textStyle?.text = val
                                        $0.displayName = val
                                    }
                                }
                            ), axis: .vertical)
                            .lineLimit(2...4)
                            .padding(12)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(.white)

                            // Font family picker
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Font")
                                    .font(.caption.bold())
                                    .foregroundStyle(AuracutTheme.textSecondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(availableFonts, id: \.self) { fontName in
                                            Button(fontName.components(separatedBy: "-").first ?? fontName) {
                                                appState.mutateSelectedClip { $0.textStyle?.fontName = fontName }
                                            }
                                            .font(.custom(fontName, size: 13))
                                            .foregroundStyle(style.fontName == fontName ? .black : .white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                style.fontName == fontName ? AuracutTheme.accentCyan : AuracutTheme.surface,
                                                in: Capsule()
                                            )
                                        }
                                    }
                                }
                            }

                            // Style controls
                            VStack(spacing: 12) {
                                HStack {
                                    Text("Size (\(Int(style.fontSize))pt)")
                                        .font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { style.fontSize },
                                        set: { val in appState.mutateSelectedClip(recordUndo: false) { $0.textStyle?.fontSize = val } }
                                    ), in: 16...96)
                                    .tint(AuracutTheme.accentCyan)
                                }

                                HStack {
                                    Text("Stroke (\(String(format: "%.1f", style.strokeWidth)))")
                                        .font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { style.strokeWidth },
                                        set: { val in appState.mutateSelectedClip(recordUndo: false) { $0.textStyle?.strokeWidth = val } }
                                    ), in: 0...8)
                                    .tint(AuracutTheme.accentCyan)
                                }

                                HStack {
                                    Text("Curved Text")
                                        .font(.caption.bold())
                                    Slider(value: Binding(
                                        get: { style.curvature },
                                        set: { val in appState.mutateSelectedClip(recordUndo: false) { $0.textStyle?.curvature = val } }
                                    ), in: -1.0...1.0)
                                    .tint(AuracutTheme.accentCyan)
                                }

                                ColorPicker("Text Color", selection: Binding(
                                    get: { Color(codable: style.textColor) },
                                    set: { c in appState.mutateSelectedClip(recordUndo: false) { $0.textStyle?.textColor = c.codableColor } }
                                ))

                                ColorPicker("Karaoke Highlight Color", selection: Binding(
                                    get: { Color(codable: style.highlightColor) },
                                    set: { c in appState.mutateSelectedClip(recordUndo: false) { $0.textStyle?.highlightColor = c.codableColor } }
                                ))

                                Toggle("Drop Shadow", isOn: Binding(
                                    get: { style.shadowEnabled },
                                    set: { val in appState.mutateSelectedClip { $0.textStyle?.shadowEnabled = val } }
                                ))
                                .tint(AuracutTheme.accentCyan)

                                Toggle("Background Pill", isOn: Binding(
                                    get: { style.backgroundPillEnabled },
                                    set: { val in appState.mutateSelectedClip { $0.textStyle?.backgroundPillEnabled = val } }
                                ))
                                .tint(AuracutTheme.accentCyan)
                            }
                            .padding(14)
                            .background(AuracutTheme.surface, in: RoundedRectangle(cornerRadius: 14))

                            // Text Animation Presets
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Animation Preset")
                                    .font(.caption.bold())
                                    .foregroundStyle(AuracutTheme.textSecondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(TextAnimationPreset.allCases) { anim in
                                            Button(anim.rawValue) {
                                                appState.mutateSelectedClip { $0.textStyle?.animation = anim }
                                            }
                                            .font(.caption.bold())
                                            .foregroundStyle(style.animation == anim ? .black : .white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(
                                                style.animation == anim ? AuracutTheme.accentCyan : AuracutTheme.surface,
                                                in: Capsule()
                                            )
                                        }
                                    }
                                }
                            }
                        }
                        .padding(16)
                    }
                } else {
                    Text("Select a text or caption clip to edit.")
                        .foregroundStyle(AuracutTheme.textSecondary)
                }
            }
            .navigationTitle("Text & Captions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
