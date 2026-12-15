import Foundation
import CoreGraphics

/// Animatable properties supported by the Auracut Keyframe Engine.
public enum KeyframeProperty: String, Codable, CaseIterable, Sendable, Identifiable {
    case positionX
    case positionY
    case scale
    case rotation
    case opacity
    case volume

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .positionX: return "Position X"
        case .positionY: return "Position Y"
        case .scale: return "Scale"
        case .rotation: return "Rotation"
        case .opacity: return "Opacity"
        case .volume: return "Volume"
        }
    }

    public var systemImage: String {
        switch self {
        case .positionX: return "arrow.left.and.right"
        case .positionY: return "arrow.up.and.down"
        case .scale: return "arrow.up.left.and.arrow.down.right"
        case .rotation: return "rotate.right"
        case .opacity: return "circle.lefthalf.filled"
        case .volume: return "speaker.wave.2"
        }
    }

    public var defaultValue: Double {
        switch self {
        case .positionX, .positionY, .rotation: return 0.0
        case .scale, .opacity, .volume: return 1.0
        }
    }

    public var valueRange: ClosedRange<Double> {
        switch self {
        case .positionX, .positionY: return -1.0...1.0
        case .scale: return 0.05...5.0
        case .rotation: return -360.0...360.0
        case .opacity: return 0.0...1.0
        case .volume: return 0.0...2.0
        }
    }
}

/// Interpolation easing curve between two consecutive keyframes.
public enum InterpolationCurve: String, Codable, CaseIterable, Sendable, Identifiable {
    case linear
    case easeIn
    case easeOut
    case easeInOut
    case cubicBezier

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .linear: return "Linear"
        case .easeIn: return "Ease In"
        case .easeOut: return "Ease Out"
        case .easeInOut: return "Ease In/Out"
        case .cubicBezier: return "Custom Bezier"
        }
    }

    /// Standard cubic Bezier control points (p1x, p1y, p2x, p2y) in [0, 1] x [0, 1].
    public var defaultControlPoints: BezierControlPoints {
        switch self {
        case .linear:
            return BezierControlPoints(x1: 0.0, y1: 0.0, x2: 1.0, y2: 1.0)
        case .easeIn:
            return BezierControlPoints(x1: 0.42, y1: 0.0, x2: 1.0, y2: 1.0)
        case .easeOut:
            return BezierControlPoints(x1: 0.0, y1: 0.0, x2: 0.58, y2: 1.0)
        case .easeInOut:
            return BezierControlPoints(x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0)
        case .cubicBezier:
            return BezierControlPoints(x1: 0.25, y1: 0.1, x2: 0.25, y2: 1.0)
        }
    }
}

public struct BezierControlPoints: Codable, Equatable, Hashable, Sendable {
    public var x1: Double
    public var y1: Double
    public var x2: Double
    public var y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    /// Evaluates the cubic Bezier easing Y value for normalized time `t` in [0, 1]
    /// using Newton-Raphson iteration to invert B_x(u) = t.
    public func evaluate(at t: Double) -> Double {
        let clampedT = min(max(t, 0.0), 1.0)
        if clampedT == 0.0 || clampedT == 1.0 { return clampedT }

        var u = clampedT
        for _ in 0..<8 {
            let x = sampleCurve(u, p1: x1, p2: x2) - clampedT
            if abs(x) < 1e-6 { break }
            let dx = sampleCurveDerivative(u, p1: x1, p2: x2)
            if abs(dx) < 1e-6 { break }
            u -= x / dx
            u = min(max(u, 0.0), 1.0)
        }
        return sampleCurve(u, p1: y1, p2: y2)
    }

    private func sampleCurve(_ u: Double, p1: Double, p2: Double) -> Double {
        let inv = 1.0 - u
        return 3.0 * inv * inv * u * p1 + 3.0 * inv * u * u * p2 + u * u * u
    }

    private func sampleCurveDerivative(_ u: Double, p1: Double, p2: Double) -> Double {
        let inv = 1.0 - u
        return 3.0 * inv * inv * p1 + 6.0 * inv * u * (p2 - p1) + 3.0 * u * u * (1.0 - p2)
    }
}

/// A single keyframe attached to a clip at a relative local timestamp (seconds from clip start).
public struct Keyframe: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var property: KeyframeProperty
    /// Time offset relative to the clip's timeline start (seconds).
    public var timeOffset: Double
    public var value: Double
    public var curve: InterpolationCurve
    public var customBezier: BezierControlPoints?

    public init(
        id: UUID = UUID(),
        property: KeyframeProperty,
        timeOffset: Double,
        value: Double,
        curve: InterpolationCurve = .easeInOut,
        customBezier: BezierControlPoints? = nil
    ) {
        self.id = id
        self.property = property
        self.timeOffset = max(0.0, timeOffset)
        self.value = value
        self.curve = curve
        self.customBezier = customBezier
    }

    public var effectiveBezier: BezierControlPoints {
        if curve == .cubicBezier, let customBezier {
            return customBezier
        }
        return curve.defaultControlPoints
    }
}

/// Evaluates keyframe tracks with linear and cubic Bezier interpolation.
public enum KeyframeEvaluator: Sendable {
    public static func value(
        for property: KeyframeProperty,
        at localTime: Double,
        keyframes: [Keyframe],
        fallback: Double
    ) -> Double {
        let filtered = keyframes
            .filter { $0.property == property }
            .sorted { $0.timeOffset < $1.timeOffset }

        guard !filtered.isEmpty else { return fallback }
        if filtered.count == 1 { return filtered[0].value }
        if localTime <= filtered[0].timeOffset { return filtered[0].value }
        if localTime >= filtered[filtered.count - 1].timeOffset { return filtered[filtered.count - 1].value }

        for index in 0..<(filtered.count - 1) {
            let k0 = filtered[index]
            let k1 = filtered[index + 1]
            if localTime >= k0.timeOffset && localTime <= k1.timeOffset {
                let span = k1.timeOffset - k0.timeOffset
                guard span > 1e-6 else { return k1.value }
                let normalizedT = (localTime - k0.timeOffset) / span
                let easedT: Double
                if k0.curve == .linear {
                    easedT = normalizedT
                } else {
                    easedT = k0.effectiveBezier.evaluate(at: normalizedT)
                }
                return k0.value + (k1.value - k0.value) * easedT
            }
        }
        return fallback
    }
}
