import SwiftUI

/// Fixed-center or timeline-aligned precision playhead indicator with glowing cyan needle.
public struct PlayheadView: View {
    let xPosition: CGFloat
    let height: CGFloat

    public init(xPosition: CGFloat, height: CGFloat) {
        self.xPosition = xPosition
        self.height = height
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top playhead cap
            PlayheadCapShape()
                .fill(AuracutTheme.accentCyan)
                .frame(width: 12, height: 10)
                .shadow(color: AuracutTheme.accentCyan.opacity(0.6), radius: 4)

            // Vertical hairline needle
            Rectangle()
                .fill(AuracutTheme.accentCyan)
                .frame(width: 2, height: max(20, height - 10))
                .shadow(color: AuracutTheme.accentCyan.opacity(0.45), radius: 3)
        }
        .position(x: xPosition, y: height * 0.5)
        .allowsHitTesting(false)
    }
}

private struct PlayheadCapShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        p.closeSubpath()
        return p
    }
}
