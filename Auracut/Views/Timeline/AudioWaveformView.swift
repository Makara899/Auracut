import SwiftUI

/// Renders an audio clip's RMS amplitude waveform, fade-in/fade-out ramps,
/// and yellow transient beat marker dots (`beatMarkers`).
public struct AudioWaveformView: View {
    let clip: Clip
    let projectId: UUID
    let width: CGFloat
    let isSelected: Bool

    @State private var waveform: WaveformData = .empty

    public init(clip: Clip, projectId: UUID, width: CGFloat, isSelected: Bool) {
        self.clip = clip
        self.projectId = projectId
        self.width = width
        self.isSelected = isSelected
    }

    public var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(hex: 0x16324A))

            Canvas { context, size in
                let samples = waveform.samples
                if !samples.isEmpty {
                    let barWidth = max(1.5, size.width / CGFloat(samples.count))
                    let midY = size.height * 0.58

                    for (index, amp) in samples.enumerated() {
                        let x = CGFloat(index) * barWidth
                        let h = max(3, CGFloat(amp) * (size.height * 0.72))
                        let rect = CGRect(x: x, y: midY - h * 0.5, width: max(1, barWidth * 0.68), height: h)
                        context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(AuracutTheme.accentCyan.opacity(0.82)))
                    }
                }

                // Yellow beat marker dots
                let duration = max(0.1, clip.timelineDuration)
                for beat in clip.beatMarkers {
                    let ratio = beat / duration
                    guard ratio >= 0 && ratio <= 1 else { continue }
                    let bx = CGFloat(ratio) * size.width
                    let dot = CGRect(x: bx - 3, y: size.height - 9, width: 6, height: 6)
                    context.fill(Path(ellipseIn: dot), with: .color(AuracutTheme.beatYellow))
                }
            }

            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.system(size: 9, weight: .bold))
                Text(clip.displayName)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                if clip.voiceEffect != .none {
                    Text(clip.voiceEffect.rawValue)
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(AuracutTheme.accentCyan.opacity(0.25), in: Capsule())
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.top, 3)
        }
        .frame(width: max(28, width), height: 42)
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isSelected ? AuracutTheme.accentCyan : Color.white.opacity(0.15), lineWidth: isSelected ? 2 : 1)
        )
        .task(id: clip.activeMediaPath) {
            guard let url = ProjectPersistenceManager.shared.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: projectId) else {
                return
            }
            let count = max(32, min(240, Int(width / 3)))
            waveform = await WaveformGenerator.shared.waveform(for: url, targetSampleCount: count)
        }
    }
}
