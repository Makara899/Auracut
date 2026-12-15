import Foundation
import CoreGraphics

// MARK: - Color Grading Parameters

public struct ColorGradingParameters: Codable, Equatable, Hashable, Sendable {
    public var brightness: Double    // -1.0 ... 1.0
    public var contrast: Double      //  0.0 ... 2.0 (default 1.0)
    public var saturation: Double    //  0.0 ... 2.0 (default 1.0)
    public var exposure: Double      // -2.0 ... 2.0 (default 0.0)
    public var sharpen: Double       //  0.0 ... 2.0 (default 0.0)
    public var highlights: Double    // -1.0 ... 1.0 (default 0.0)
    public var shadows: Double       // -1.0 ... 1.0 (default 0.0)
    public var temperature: Double   // -1.0 ... 1.0 (default 0.0, cool to warm)
    public var tint: Double          // -1.0 ... 1.0 (default 0.0, green to magenta)
    public var vignette: Double      //  0.0 ... 1.0 (default 0.0)
    public var grain: Double         //  0.0 ... 1.0 (default 0.0)

    public init(
        brightness: Double = 0.0,
        contrast: Double = 1.0,
        saturation: Double = 1.0,
        exposure: Double = 0.0,
        sharpen: Double = 0.0,
        highlights: Double = 0.0,
        shadows: Double = 0.0,
        temperature: Double = 0.0,
        tint: Double = 0.0,
        vignette: Double = 0.0,
        grain: Double = 0.0
    ) {
        self.brightness = brightness
        self.contrast = contrast
        self.saturation = saturation
        self.exposure = exposure
        self.sharpen = sharpen
        self.highlights = highlights
        self.shadows = shadows
        self.temperature = temperature
        self.tint = tint
        self.vignette = vignette
        self.grain = grain
    }

    public static let neutral = ColorGradingParameters()

    public var isNeutral: Bool {
        self == .neutral
    }
}

// MARK: - 3D LUT / Cinematic Filter Library

public enum FilterCategory: String, Codable, CaseIterable, Sendable, Identifiable {
    case portrait = "Portrait"
    case film = "Film"
    case vintage = "Vintage"
    case cyberpunk = "Cyberpunk"
    case bw = "B&W"

    public var id: String { rawValue }
}

public struct FilterPreset: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var category: FilterCategory
    /// Procedural 3D LUT / tonal curve profile parameters so every preset works out-of-the-box with zero external assets.
    public var grading: ColorGradingParameters
    public var colorMatrixLift: SIMD3<Float>
    public var colorMatrixGain: SIMD3<Float>
    public var splitToneWarmth: Float

    public init(
        id: String,
        name: String,
        category: FilterCategory,
        grading: ColorGradingParameters,
        colorMatrixLift: SIMD3<Float> = .zero,
        colorMatrixGain: SIMD3<Float> = SIMD3<Float>(1, 1, 1),
        splitToneWarmth: Float = 0.0
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.grading = grading
        self.colorMatrixLift = colorMatrixLift
        self.colorMatrixGain = colorMatrixGain
        self.splitToneWarmth = splitToneWarmth
    }

    public static let builtInPresets: [FilterPreset] = [
        // Portrait
        FilterPreset(
            id: "portrait_glow",
            name: "Soft Glow",
            category: .portrait,
            grading: ColorGradingParameters(brightness: 0.05, contrast: 0.95, saturation: 1.08, highlights: -0.1, shadows: 0.15, temperature: 0.12),
            colorMatrixLift: SIMD3<Float>(0.02, 0.01, 0.0),
            colorMatrixGain: SIMD3<Float>(1.04, 1.01, 0.98)
        ),
        FilterPreset(
            id: "portrait_ivory",
            name: "Ivory Skin",
            category: .portrait,
            grading: ColorGradingParameters(brightness: 0.08, contrast: 1.04, saturation: 0.92, exposure: 0.15, temperature: 0.06, tint: 0.05)
        ),
        // Film
        FilterPreset(
            id: "film_kodak2383",
            name: "Cine 2383",
            category: .film,
            grading: ColorGradingParameters(contrast: 1.18, saturation: 1.12, highlights: -0.15, shadows: -0.08, temperature: 0.14, vignette: 0.25, grain: 0.18),
            colorMatrixLift: SIMD3<Float>(0.0, 0.02, 0.04),
            colorMatrixGain: SIMD3<Float>(1.08, 1.02, 0.92),
            splitToneWarmth: 0.25
        ),
        FilterPreset(
            id: "film_teal_orange",
            name: "Teal & Orange",
            category: .film,
            grading: ColorGradingParameters(contrast: 1.22, saturation: 1.18, temperature: 0.18, tint: -0.06, vignette: 0.30),
            colorMatrixLift: SIMD3<Float>(-0.02, 0.04, 0.07),
            colorMatrixGain: SIMD3<Float>(1.12, 1.00, 0.88),
            splitToneWarmth: 0.35
        ),
        // Vintage
        FilterPreset(
            id: "vintage_1978",
            name: "Super 8 '78",
            category: .vintage,
            grading: ColorGradingParameters(brightness: 0.03, contrast: 0.88, saturation: 0.78, temperature: 0.28, tint: 0.08, vignette: 0.42, grain: 0.45),
            colorMatrixLift: SIMD3<Float>(0.05, 0.04, 0.01),
            colorMatrixGain: SIMD3<Float>(1.06, 0.98, 0.84)
        ),
        FilterPreset(
            id: "vintage_polaroid",
            name: "Instant Fade",
            category: .vintage,
            grading: ColorGradingParameters(brightness: 0.06, contrast: 0.90, saturation: 0.85, shadows: 0.22, temperature: 0.15, grain: 0.25),
            colorMatrixLift: SIMD3<Float>(0.04, 0.05, 0.06)
        ),
        // Cyberpunk
        FilterPreset(
            id: "cyber_neon",
            name: "Neon Tokyo",
            category: .cyberpunk,
            grading: ColorGradingParameters(contrast: 1.28, saturation: 1.38, temperature: -0.22, tint: 0.28, vignette: 0.35),
            colorMatrixLift: SIMD3<Float>(0.05, 0.0, 0.10),
            colorMatrixGain: SIMD3<Float>(0.92, 1.08, 1.18)
        ),
        FilterPreset(
            id: "cyber_vapor",
            name: "Synthwave",
            category: .cyberpunk,
            grading: ColorGradingParameters(contrast: 1.16, saturation: 1.45, temperature: -0.15, tint: 0.36, grain: 0.12),
            colorMatrixLift: SIMD3<Float>(0.08, 0.0, 0.12),
            colorMatrixGain: SIMD3<Float>(1.14, 0.92, 1.15)
        ),
        // B&W
        FilterPreset(
            id: "bw_noir",
            name: "Silver Noir",
            category: .bw,
            grading: ColorGradingParameters(contrast: 1.38, saturation: 0.0, shadows: -0.18, vignette: 0.45, grain: 0.30)
        ),
        FilterPreset(
            id: "bw_leica",
            name: "Mono Street",
            category: .bw,
            grading: ColorGradingParameters(brightness: 0.04, contrast: 1.18, saturation: 0.0, sharpen: 0.35, grain: 0.15)
        )
    ]

    public static func preset(withId id: String?) -> FilterPreset? {
        guard let id else { return nil }
        return builtInPresets.first { $0.id == id }
    }
}

// MARK: - Transitions (Metal Accelerated)

public enum TransitionType: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case crossDissolve
    case whiteFlash
    case blackFade
    case slideLeft
    case slideRight
    case whipPanBlur
    case spin
    case glitch
    case zoomIn
    case zoomOut

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .crossDissolve: return "Cross Dissolve"
        case .whiteFlash: return "White Flash"
        case .blackFade: return "Black Fade"
        case .slideLeft: return "Slide Left"
        case .slideRight: return "Slide Right"
        case .whipPanBlur: return "Whip Pan"
        case .spin: return "Spin"
        case .glitch: return "Glitch"
        case .zoomIn: return "Zoom In"
        case .zoomOut: return "Zoom Out"
        }
    }

    public var shaderIndex: Int32 {
        switch self {
        case .none: return 0
        case .crossDissolve: return 1
        case .whiteFlash: return 2
        case .blackFade: return 3
        case .slideLeft: return 4
        case .slideRight: return 5
        case .whipPanBlur: return 6
        case .spin: return 7
        case .glitch: return 8
        case .zoomIn: return 9
        case .zoomOut: return 10
        }
    }
}

public struct ClipTransition: Codable, Equatable, Hashable, Sendable {
    public var type: TransitionType
    /// Duration in seconds (0.1s ... 3.0s).
    public var duration: Double

    public init(type: TransitionType = .crossDissolve, duration: Double = 0.5) {
        self.type = type
        self.duration = min(max(duration, 0.1), 3.0)
    }
}

// MARK: - Blend Modes

public enum BlendModeOption: String, Codable, CaseIterable, Sendable, Identifiable {
    case normal
    case multiply
    case screen
    case overlay
    case add
    case darken

    public var id: String { rawValue }

    public var displayName: String {
        rawValue.capitalized
    }

    public var ciFilterName: String? {
        switch self {
        case .normal: return nil
        case .multiply: return "CIMultiplyBlendMode"
        case .screen: return "CIScreenBlendMode"
        case .overlay: return "CIOverlayBlendMode"
        case .add: return "CIAdditionCompositing"
        case .darken: return "CIDarkenBlendMode"
        }
    }
}

// MARK: - Masks & Cutout

public enum MaskShape: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case linear
    case mirror
    case circle
    case rectangle
    case heart
    case star

    public var id: String { rawValue }

    public var displayName: String { rawValue.capitalized }

    public var shaderIndex: Int32 {
        switch self {
        case .none: return 0
        case .linear: return 1
        case .mirror: return 2
        case .circle: return 3
        case .rectangle: return 4
        case .heart: return 5
        case .star: return 6
        }
    }
}

public struct MaskSettings: Codable, Equatable, Hashable, Sendable {
    public var shape: MaskShape
    public var centerX: Double     // 0.0 ... 1.0
    public var centerY: Double     // 0.0 ... 1.0
    public var radiusX: Double     // 0.05 ... 1.0
    public var radiusY: Double     // 0.05 ... 1.0
    public var rotation: Double    // degrees
    public var feather: Double     // 0.0 ... 0.5
    public var inverted: Bool

    public init(
        shape: MaskShape = .none,
        centerX: Double = 0.5,
        centerY: Double = 0.5,
        radiusX: Double = 0.35,
        radiusY: Double = 0.35,
        rotation: Double = 0.0,
        feather: Double = 0.05,
        inverted: Bool = false
    ) {
        self.shape = shape
        self.centerX = centerX
        self.centerY = centerY
        self.radiusX = radiusX
        self.radiusY = radiusY
        self.rotation = rotation
        self.feather = feather
        self.inverted = inverted
    }
}

public struct ChromaKeySettings: Codable, Equatable, Hashable, Sendable {
    public var enabled: Bool
    public var keyColorRed: Float
    public var keyColorGreen: Float
    public var keyColorBlue: Float
    public var intensity: Float        // 0.0 ... 1.0
    public var shadowTolerance: Float  // 0.0 ... 1.0

    public init(
        enabled: Bool = false,
        keyColorRed: Float = 0.0,
        keyColorGreen: Float = 1.0,
        keyColorBlue: Float = 0.0,
        intensity: Float = 0.35,
        shadowTolerance: Float = 0.15
    ) {
        self.enabled = enabled
        self.keyColorRed = keyColorRed
        self.keyColorGreen = keyColorGreen
        self.keyColorBlue = keyColorBlue
        self.intensity = intensity
        self.shadowTolerance = shadowTolerance
    }
}

// MARK: - Speed Curve Engine

public struct SpeedControlPoint: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    /// Normalized position along clip [0.0, 1.0]
    public var position: Double
    /// Speed multiplier [0.1, 10.0]
    public var speed: Double

    public init(id: UUID = UUID(), position: Double, speed: Double) {
        self.id = id
        self.position = min(max(position, 0.0), 1.0)
        self.speed = min(max(speed, 0.1), 10.0)
    }
}

public enum SpeedCurvePreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "None"
    case montage = "Montage"
    case hero = "Hero"
    case bullet = "Bullet"
    case jumpCut = "Jump Cut"
    case custom = "Custom"

    public var id: String { rawValue }

    public var controlPoints: [SpeedControlPoint] {
        switch self {
        case .none:
            return [
                SpeedControlPoint(position: 0.0, speed: 1.0),
                SpeedControlPoint(position: 1.0, speed: 1.0)
            ]
        case .montage:
            return [
                SpeedControlPoint(position: 0.0, speed: 0.5),
                SpeedControlPoint(position: 0.25, speed: 3.0),
                SpeedControlPoint(position: 0.5, speed: 0.6),
                SpeedControlPoint(position: 0.75, speed: 3.5),
                SpeedControlPoint(position: 1.0, speed: 1.0)
            ]
        case .hero:
            return [
                SpeedControlPoint(position: 0.0, speed: 2.5),
                SpeedControlPoint(position: 0.35, speed: 0.4),
                SpeedControlPoint(position: 0.65, speed: 0.4),
                SpeedControlPoint(position: 1.0, speed: 2.5)
            ]
        case .bullet:
            return [
                SpeedControlPoint(position: 0.0, speed: 4.5),
                SpeedControlPoint(position: 0.4, speed: 0.25),
                SpeedControlPoint(position: 0.6, speed: 0.25),
                SpeedControlPoint(position: 1.0, speed: 4.5)
            ]
        case .jumpCut:
            return [
                SpeedControlPoint(position: 0.0, speed: 1.0),
                SpeedControlPoint(position: 0.3, speed: 5.0),
                SpeedControlPoint(position: 0.5, speed: 1.0),
                SpeedControlPoint(position: 0.8, speed: 5.0),
                SpeedControlPoint(position: 1.0, speed: 1.0)
            ]
        case .custom:
            return [
                SpeedControlPoint(position: 0.0, speed: 1.0),
                SpeedControlPoint(position: 0.33, speed: 2.0),
                SpeedControlPoint(position: 0.66, speed: 0.5),
                SpeedControlPoint(position: 1.0, speed: 1.0)
            ]
        }
    }
}

public enum FrameBlendingMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "None"
    case frameBlending = "Frame Blending"
    case opticalFlow = "Optical Flow"

    public var id: String { rawValue }
}

// MARK: - Voice & Audio Effects

public enum VoiceEffectPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "Original"
    case chipmunk = "Chipmunk"
    case deep = "Deep"
    case robot = "Robot"
    case echo = "Echo"

    public var id: String { rawValue }

    /// Pitch shift in cents (1200 cents = 1 octave).
    public var pitchCents: Float {
        switch self {
        case .none: return 0
        case .chipmunk: return 900
        case .deep: return -700
        case .robot: return -150
        case .echo: return 0
        }
    }
}

// MARK: - Text Animation Presets & Caption Languages

public enum TextAnimationPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "None"
    case typewriter = "Typewriter"
    case bounce = "Bounce"
    case fade = "Fade"
    case slideUp = "Slide Up"
    case karaoke = "Karaoke Pop"

    public var id: String { rawValue }
}

public enum CaptionLanguage: String, Codable, CaseIterable, Sendable, Identifiable {
    case english = "en-US"
    case khmer = "km-KH"
    case thai = "th-TH"
    case vietnamese = "vi-VN"
    case japanese = "ja-JP"
    case korean = "ko-KR"
    case chinese = "zh-CN"
    case french = "fr-FR"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: return "English (US)"
        case .khmer: return "ភាសាខ្មែរ (Khmer)"
        case .thai: return "ไทย (Thai)"
        case .vietnamese: return "Tiếng Việt"
        case .japanese: return "日本語 (Japanese)"
        case .korean: return "한국어 (Korean)"
        case .chinese: return "中文 (Chinese)"
        case .french: return "Français"
        }
    }
}

// MARK: - Clip Animations (In / Out)

public enum ClipAnimationPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "None"
    case fade = "Fade"
    case zoomIn = "Zoom In"
    case zoomOut = "Zoom Out"
    case slideUp = "Slide Up"
    case bounce = "Bounce"
    case shake = "Shake"
    case spin = "Spin"

    public var id: String { rawValue }
}

// MARK: - Live Metal Video FX

public enum VideoFXType: String, Codable, CaseIterable, Sendable, Identifiable {
    case none = "None"
    case cameraShake = "Camera Shake"
    case rgbGlitch = "RGB Glitch"
    case neonGlow = "Neon Glow"
    case vhsScanlines = "VHS Retro"
    case blurPulse = "Blur Pulse"
    case filmFlicker = "Film Flicker"

    public var id: String { rawValue }

    public var shaderIndex: Int32 {
        switch self {
        case .none: return 0
        case .cameraShake: return 1
        case .rgbGlitch: return 2
        case .neonGlow: return 3
        case .vhsScanlines: return 4
        case .blurPulse: return 5
        case .filmFlicker: return 6
        }
    }
}

// MARK: - Word-by-Word Karaoke Caption Token

public struct CaptionWord: Codable, Equatable, Hashable, Sendable {
    public var text: String
    public var startOffset: Double
    public var endOffset: Double

    public init(text: String, startOffset: Double, endOffset: Double) {
        self.text = text
        self.startOffset = startOffset
        self.endOffset = endOffset
    }
}

public struct CodableColor: Codable, Equatable, Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let white = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
    public static let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
    public static let clear = CodableColor(red: 0, green: 0, blue: 0, alpha: 0)
    public static let cyan = CodableColor(red: 0, green: 0.898, blue: 1.0, alpha: 1)
    public static let coral = CodableColor(red: 1.0, green: 0.165, blue: 0.373, alpha: 1)
    public static let yellow = CodableColor(red: 1.0, green: 0.84, blue: 0.0, alpha: 1)
}
