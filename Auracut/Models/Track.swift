import Foundation

public enum TrackKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case primaryVideo
    case overlay
    case audio
    case text
    case adjustment

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .primaryVideo: return "Main Video"
        case .overlay: return "Overlay / PIP"
        case .audio: return "Audio"
        case .text: return "Text & Stickers"
        case .adjustment: return "Adjustments"
        }
    }

    public var systemImage: String {
        switch self {
        case .primaryVideo: return "film"
        case .overlay: return "square.on.square"
        case .audio: return "waveform"
        case .text: return "textformat"
        case .adjustment: return "slider.horizontal.3"
        }
    }
}

public struct Track: Codable, Identifiable, Equatable, Hashable, Sendable {
    public var id: UUID
    public var kind: TrackKind
    public var name: String
    public var clips: [Clip]
    public var isMuted: Bool
    public var isHidden: Bool
    public var isLocked: Bool
    public var zIndex: Int

    public init(
        id: UUID = UUID(),
        kind: TrackKind,
        name: String? = nil,
        clips: [Clip] = [],
        isMuted: Bool = false,
        isHidden: Bool = false,
        isLocked: Bool = false,
        zIndex: Int = 0
    ) {
        self.id = id
        self.kind = kind
        self.name = name ?? kind.displayName
        self.clips = clips
        self.isMuted = isMuted
        self.isHidden = isHidden
        self.isLocked = isLocked
        self.zIndex = zIndex
    }

    public var duration: Double {
        clips.map(\.timelineEndTime).max() ?? 0.0
    }

    /// Closes all gaps magnetically on the primary storyline.
    public mutating func packMagnetically() {
        guard kind == .primaryVideo else { return }
        clips.sort { $0.timelineStartTime < $1.timelineStartTime }
        var cursor = 0.0
        for index in clips.indices {
            clips[index].timelineStartTime = cursor
            let overlap = (index < clips.count - 1) ? (clips[index].transitionOut?.duration ?? 0.0) * 0.5 : 0.0
            cursor += max(0.05, clips[index].timelineDuration - overlap)
        }
    }
}
