import SwiftUI

/// CapCut's iconic fixed-center crisp white vertical playhead line.
public struct PlayheadView: View {
    let xPosition: CGFloat
    let height: CGFloat

    public init(xPosition: CGFloat, height: CGFloat) {
        self.xPosition = xPosition
        self.height = height
    }

    public var body: some View {
        Rectangle()
            .fill(Color.white)
            .frame(width: 2.5, height: max(20, height))
            .clipShape(Capsule())
            .shadow(color: .black.opacity(0.85), radius: 2)
            .position(x: xPosition, y: height * 0.5)
            .allowsHitTesting(false)
    }
}
