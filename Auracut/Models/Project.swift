import Foundation
import CoreGraphics

public enum AspectRatioPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case portrait9x16 = "9:16"
    case landscape16x9 = "16:9"
    case square1x1 = "1:1"
    case social4x5 = "4:5"
    case cinema235 = "2.35:1"

    public var id: String { rawValue }

    public var ratio: CGFloat {
        switch self {
        case .portrait9x16: return 9.0 / 16.0
        case .landscape16x9: return 16.0 / 9.0
        case .square1x1: return 1.0
        case .social4x5: return 4.0 / 5.0
        case .cinema235: return 2.35
        }
    }

    public var subtitle: String {
        switch self {
        case .portrait9x16: return "TikTok / Reels"
        case .landscape16x9: return "YouTube"
        case .square1x1: return "Instagram"
        case .social4x5: return "Portrait Feed"
        case .cinema235: return "CinemaScope"
        }
    }

    /// Computes even pixel dimensions for a target short-edge resolution (e.g., 1080).
    public func renderSize(baseHeight: Int = 1080) -> CGSize {
        let base = CGFloat(baseHeight)
        let rawWidth: CGFloat
        let rawHeight: CGFloat
        if ratio >= 1.0 {
            rawHeight = base
            rawWidth = base * ratio
        } else {
            rawWidth = base
            rawHeight = base / ratio
        }
        // H.264 / HEVC require even pixel dimensions
        let evenW = max(2, Int((rawWidth / 2.0).rounded()) * 2)
        let evenH = max(2, Int((rawHeight / 2.0).rounded()) * 2)
        return CGSize(width: evenW, height: evenH)
    }
}

public enum CanvasBackgroundStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case solidColor = "Color"
    case gradient = "Gradient"
    case blurredVideo = "Blur"

    public var id: String { rawValue }
}

public struct CanvasBackground: Codable, Equatable, Hashable, Sendable {
    public var style: CanvasBackgroundStyle
    public var primaryColor: CodableColor
    public var secondaryColor: CodableColor
    public var blurRadius: Double

    public init(
        style: CanvasBackgroundStyle = .solidColor,
        primaryColor: CodableColor = .black,
        secondaryColor: CodableColor = CodableColor(red: 0.05, green: 0.12, blue: 0.18, alpha: 1.0),
        blurRadius: Double = 28.0
    ) {
        self.style = style
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.blurRadius = blurRadius
    }
}

public struct Project: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var createdAt: Date
    public var updatedAt: Date
    public var aspectRatio: AspectRatioPreset
    public var frameRate: Int
    public var canvasBackground: CanvasBackground
    public var tracks: [Track]
    public var thumbnailRelativePath: String?

    public init(
        id: UUID = UUID(),
        name: String = "Untitled Project",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        aspectRatio: AspectRatioPreset = .portrait9x16,
        frameRate: Int = 30,
        canvasBackground: CanvasBackground = CanvasBackground(),
        tracks: [Track]? = nil,
        thumbnailRelativePath: String? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.aspectRatio = aspectRatio
        self.frameRate = frameRate
        self.canvasBackground = canvasBackground
        self.tracks = tracks ?? [
            Track(kind: .primaryVideo, name: "Main Video", zIndex: 0),
            Track(kind: .overlay, name: "Overlay 1", zIndex: 10),
            Track(kind: .audio, name: "Audio 1", zIndex: 20),
            Track(kind: .text, name: "Text & Captions", zIndex: 30),
            Track(kind: .adjustment, name: "Adjustments", zIndex: 40)
        ]
        self.thumbnailRelativePath = thumbnailRelativePath
    }

    public var duration: Double {
        max(0.0, tracks.map(\.duration).max() ?? 0.0)
    }

    public var primaryTrackIndex: Int {
        tracks.firstIndex(where: { $0.kind == .primaryVideo }) ?? 0
    }

    public var formattedDuration: String {
        let totalSeconds = Int(duration.rounded())
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

public struct ProjectSummary: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let updatedAt: Date
    public let duration: Double
    public let aspectRatio: AspectRatioPreset
    public let fileSizeBytes: Int64
    public let thumbnailURL: URL?

    public var formattedDuration: String {
        let totalSeconds = Int(duration.rounded())
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    public var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSizeBytes, countStyle: .file)
    }
}
