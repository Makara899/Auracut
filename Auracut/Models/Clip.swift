import Foundation
import CoreGraphics

public enum ClipType: String, Codable, CaseIterable, Sendable {
    case video
    case image
    case audio
    case text
    case sticker
    case adjustment
}

public struct ClipCropRect: Codable, Equatable, Hashable, Sendable {
    public var left: Double    // 0.0 ... 0.45
    public var right: Double   // 0.0 ... 0.45
    public var top: Double     // 0.0 ... 0.45
    public var bottom: Double  // 0.0 ... 0.45

    public init(left: Double = 0, right: Double = 0, top: Double = 0, bottom: Double = 0) {
        self.left = min(max(left, 0), 0.45)
        self.right = min(max(right, 0), 0.45)
        self.top = min(max(top, 0), 0.45)
        self.bottom = min(max(bottom, 0), 0.45)
    }

    public static let none = ClipCropRect()
    public var isNone: Bool { left < 0.001 && right < 0.001 && top < 0.001 && bottom < 0.001 }
}

public struct ClipTransform: Codable, Equatable, Hashable, Sendable {
    /// Normalized translation relative to canvas center (-1.0 ... 1.0)
    public var positionX: Double
    public var positionY: Double
    /// Scale factor (1.0 = fit canvas)
    public var scale: Double
    /// Rotation in degrees
    public var rotation: Double
    /// Opacity (0.0 ... 1.0)
    public var opacity: Double
    public var flipHorizontal: Bool
    public var flipVertical: Bool

    public init(
        positionX: Double = 0.0,
        positionY: Double = 0.0,
        scale: Double = 1.0,
        rotation: Double = 0.0,
        opacity: Double = 1.0,
        flipHorizontal: Bool = false,
        flipVertical: Bool = false
    ) {
        self.positionX = positionX
        self.positionY = positionY
        self.scale = scale
        self.rotation = rotation
        self.opacity = opacity
        self.flipHorizontal = flipHorizontal
        self.flipVertical = flipVertical
    }

    public static let identity = ClipTransform()
}

public struct TextOverlayStyle: Codable, Equatable, Hashable, Sendable {
    public var text: String
    public var fontName: String
    public var fontSize: Double
    public var textColor: CodableColor
    public var highlightColor: CodableColor
    public var strokeColor: CodableColor
    public var strokeWidth: Double
    public var shadowEnabled: Bool
    public var shadowRadius: Double
    public var backgroundPillEnabled: Bool
    public var backgroundPillColor: CodableColor
    public var curvature: Double // -1.0 ... 1.0 (0 = straight)
    public var animation: TextAnimationPreset
    public var animationDuration: Double
    public var captionWords: [CaptionWord]

    public init(
        text: String = "Auracut Title",
        fontName: String = "AvenirNext-Heavy",
        fontSize: Double = 48,
        textColor: CodableColor = .white,
        highlightColor: CodableColor = .yellow,
        strokeColor: CodableColor = .black,
        strokeWidth: Double = 2.0,
        shadowEnabled: Bool = true,
        shadowRadius: Double = 6.0,
        backgroundPillEnabled: Bool = false,
        backgroundPillColor: CodableColor = CodableColor(red: 0, green: 0, blue: 0, alpha: 0.65),
        curvature: Double = 0.0,
        animation: TextAnimationPreset = .fade,
        animationDuration: Double = 0.45,
        captionWords: [CaptionWord] = []
    ) {
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.textColor = textColor
        self.highlightColor = highlightColor
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.shadowEnabled = shadowEnabled
        self.shadowRadius = shadowRadius
        self.backgroundPillEnabled = backgroundPillEnabled
        self.backgroundPillColor = backgroundPillColor
        self.curvature = curvature
        self.animation = animation
        self.animationDuration = animationDuration
        self.captionWords = captionWords
    }
}

public struct Clip: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var type: ClipType
    public var displayName: String

    /// Relative filename inside the project's Media folder or bookmark/URL string.
    public var mediaRelativePath: String?
    /// Original un-trimmed media duration in seconds.
    public var sourceDuration: Double
    /// Trim start inside source media (seconds).
    public var sourceStartTime: Double
    /// Trim duration inside source media (seconds).
    public var sourceTrimDuration: Double
    /// Position on the timeline (seconds).
    public var timelineStartTime: Double

    // MARK: Speed & Reverse
    /// Constant speed multiplier (0.1x ... 100x).
    public var speed: Double
    public var preservePitch: Bool
    public var speedCurvePreset: SpeedCurvePreset
    public var speedCurvePoints: [SpeedControlPoint]
    public var frameBlending: FrameBlendingMode
    public var isReversed: Bool
    public var reversedMediaRelativePath: String?
    public var isFreezeFrame: Bool

    // MARK: Transform, Crop, Blend & Keyframes
    public var transform: ClipTransform
    public var crop: ClipCropRect
    public var blendMode: BlendModeOption
    public var keyframes: [Keyframe]

    // MARK: Visual Effects, Grading, Cutout, Animations & Masks
    public var colorGrading: ColorGradingParameters
    public var filterPresetId: String?
    public var filterIntensity: Double // 0.0 ... 1.0
    public var videoFX: VideoFXType
    public var videoFXIntensity: Double // 0.0 ... 1.0
    public var animationIn: ClipAnimationPreset
    public var animationOut: ClipAnimationPreset
    public var animationDuration: Double
    public var aiBackgroundRemoval: Bool
    public var chromaKey: ChromaKeySettings
    public var mask: MaskSettings
    public var transitionOut: ClipTransition?

    // MARK: Audio Properties
    public var volume: Double          // 0.0 ... 2.0
    public var isMuted: Bool
    public var fadeInDuration: Double  // seconds
    public var fadeOutDuration: Double // seconds
    public var noiseReductionEnabled: Bool
    public var autoDuckingEnabled: Bool
    public var voiceEffect: VoiceEffectPreset
    public var processedAudioRelativePath: String?
    public var beatMarkers: [Double]   // local offsets in seconds

    // MARK: Text / Sticker Properties
    public var textStyle: TextOverlayStyle?
    public var stickerSymbol: String?
    public var faceTracked: Bool

    public init(
        id: UUID = UUID(),
        type: ClipType,
        displayName: String,
        mediaRelativePath: String? = nil,
        sourceDuration: Double = 5.0,
        sourceStartTime: Double = 0.0,
        sourceTrimDuration: Double? = nil,
        timelineStartTime: Double = 0.0,
        speed: Double = 1.0,
        preservePitch: Bool = true,
        speedCurvePreset: SpeedCurvePreset = .none,
        speedCurvePoints: [SpeedControlPoint] = SpeedCurvePreset.none.controlPoints,
        frameBlending: FrameBlendingMode = .none,
        isReversed: Bool = false,
        reversedMediaRelativePath: String? = nil,
        isFreezeFrame: Bool = false,
        transform: ClipTransform = .identity,
        crop: ClipCropRect = .none,
        blendMode: BlendModeOption = .normal,
        keyframes: [Keyframe] = [],
        colorGrading: ColorGradingParameters = .neutral,
        filterPresetId: String? = nil,
        filterIntensity: Double = 1.0,
        videoFX: VideoFXType = .none,
        videoFXIntensity: Double = 0.7,
        animationIn: ClipAnimationPreset = .none,
        animationOut: ClipAnimationPreset = .none,
        animationDuration: Double = 0.45,
        aiBackgroundRemoval: Bool = false,
        chromaKey: ChromaKeySettings = ChromaKeySettings(),
        mask: MaskSettings = MaskSettings(),
        transitionOut: ClipTransition? = nil,
        volume: Double = 1.0,
        isMuted: Bool = false,
        fadeInDuration: Double = 0.0,
        fadeOutDuration: Double = 0.0,
        noiseReductionEnabled: Bool = false,
        autoDuckingEnabled: Bool = false,
        voiceEffect: VoiceEffectPreset = .none,
        processedAudioRelativePath: String? = nil,
        beatMarkers: [Double] = [],
        textStyle: TextOverlayStyle? = nil,
        stickerSymbol: String? = nil,
        faceTracked: Bool = false
    ) {
        self.id = id
        self.type = type
        self.displayName = displayName
        self.mediaRelativePath = mediaRelativePath
        self.sourceDuration = max(0.05, sourceDuration)
        self.sourceStartTime = max(0.0, sourceStartTime)
        self.sourceTrimDuration = max(0.05, sourceTrimDuration ?? sourceDuration)
        self.timelineStartTime = max(0.0, timelineStartTime)
        self.speed = min(max(speed, 0.1), 100.0)
        self.preservePitch = preservePitch
        self.speedCurvePreset = speedCurvePreset
        self.speedCurvePoints = speedCurvePoints
        self.frameBlending = frameBlending
        self.isReversed = isReversed
        self.reversedMediaRelativePath = reversedMediaRelativePath
        self.isFreezeFrame = isFreezeFrame
        self.transform = transform
        self.crop = crop
        self.blendMode = blendMode
        self.keyframes = keyframes
        self.colorGrading = colorGrading
        self.filterPresetId = filterPresetId
        self.filterIntensity = min(max(filterIntensity, 0.0), 1.0)
        self.videoFX = videoFX
        self.videoFXIntensity = min(max(videoFXIntensity, 0.0), 1.0)
        self.animationIn = animationIn
        self.animationOut = animationOut
        self.animationDuration = min(max(animationDuration, 0.1), 2.5)
        self.aiBackgroundRemoval = aiBackgroundRemoval
        self.chromaKey = chromaKey
        self.mask = mask
        self.transitionOut = transitionOut
        self.volume = min(max(volume, 0.0), 2.0)
        self.isMuted = isMuted
        self.fadeInDuration = max(0.0, fadeInDuration)
        self.fadeOutDuration = max(0.0, fadeOutDuration)
        self.noiseReductionEnabled = noiseReductionEnabled
        self.autoDuckingEnabled = autoDuckingEnabled
        self.voiceEffect = voiceEffect
        self.processedAudioRelativePath = processedAudioRelativePath
        self.beatMarkers = beatMarkers
        self.textStyle = textStyle
        self.stickerSymbol = stickerSymbol
        self.faceTracked = faceTracked
    }

    /// Effective speed factor taking curve presets into account.
    public var averageSpeed: Double {
        if speedCurvePreset == .none || speedCurvePoints.count < 2 {
            return max(0.1, speed)
        }
        let sorted = speedCurvePoints.sorted { $0.position < $1.position }
        var integral = 0.0
        for i in 0..<(sorted.count - 1) {
            let dx = sorted[i + 1].position - sorted[i].position
            let avgY = 0.5 * (sorted[i].speed + sorted[i + 1].speed)
            integral += dx * avgY
        }
        return max(0.1, integral)
    }

    /// Duration on the timeline after applying speed / speed curve.
    public var timelineDuration: Double {
        switch type {
        case .video, .audio:
            return max(0.05, sourceTrimDuration / averageSpeed)
        case .image, .text, .sticker, .adjustment:
            return max(0.05, sourceTrimDuration)
        }
    }

    public var timelineEndTime: Double {
        timelineStartTime + timelineDuration
    }

    /// Evaluates the clip's transform at a given timeline timestamp.
    public func evaluatedTransform(at timelineTime: Double) -> ClipTransform {
        let localTime = max(0.0, timelineTime - timelineStartTime)
        return ClipTransform(
            positionX: KeyframeEvaluator.value(for: .positionX, at: localTime, keyframes: keyframes, fallback: transform.positionX),
            positionY: KeyframeEvaluator.value(for: .positionY, at: localTime, keyframes: keyframes, fallback: transform.positionY),
            scale: KeyframeEvaluator.value(for: .scale, at: localTime, keyframes: keyframes, fallback: transform.scale),
            rotation: KeyframeEvaluator.value(for: .rotation, at: localTime, keyframes: keyframes, fallback: transform.rotation),
            opacity: KeyframeEvaluator.value(for: .opacity, at: localTime, keyframes: keyframes, fallback: transform.opacity),
            flipHorizontal: transform.flipHorizontal,
            flipVertical: transform.flipVertical
        )
    }

    /// Evaluates volume at a given timeline timestamp.
    public func evaluatedVolume(at timelineTime: Double) -> Double {
        if isMuted { return 0.0 }
        let localTime = max(0.0, timelineTime - timelineStartTime)
        var base = KeyframeEvaluator.value(for: .volume, at: localTime, keyframes: keyframes, fallback: volume)
        if fadeInDuration > 0, localTime < fadeInDuration {
            base *= max(0.0, localTime / fadeInDuration)
        }
        let remaining = timelineDuration - localTime
        if fadeOutDuration > 0, remaining < fadeOutDuration {
            base *= max(0.0, remaining / fadeOutDuration)
        }
        return min(max(base, 0.0), 2.0)
    }

    /// Resolves the active media path (processed audio or reversed video if active).
    public var activeMediaPath: String? {
        if type == .audio, let processedAudioRelativePath, (voiceEffect != .none || noiseReductionEnabled) {
            return processedAudioRelativePath
        }
        if isReversed, let reversedMediaRelativePath {
            return reversedMediaRelativePath
        }
        return mediaRelativePath
    }
}
