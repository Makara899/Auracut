import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import UIKit

// MARK: - Lock-Protected Live Render State (Zero-Rebuild Preview Updates!)

/// Allows real-time slider, color, FX, transform, and text edits to reflect in `AuracutVideoCompositor`
/// instantaneously without tearing down or rebuilding `AVPlayerItem` (eliminates iPhone 11 freezes!).
public final class LiveRenderState: @unchecked Sendable {
    public static let shared = LiveRenderState()
    private let lock = NSLock()
    private var latestProject: Project?
    private var latestBypassEffects: Bool = false

    private init() {}

    public func update(project: Project?, bypassEffects: Bool) {
        lock.lock()
        latestProject = project
        latestBypassEffects = bypassEffects
        lock.unlock()
    }

    public func snapshot(fallbackProject: Project, fallbackBypass: Bool, isPreview: Bool) -> (Project, Bool) {
        guard isPreview else { return (fallbackProject, fallbackBypass) }
        lock.lock()
        let p = latestProject ?? fallbackProject
        let b = latestBypassEffects
        lock.unlock()
        return (p, b)
    }
}

// MARK: - Custom Video Composition Instruction

public final class AuracutCompositionInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    public let timeRange: CMTimeRange
    public let enablePostProcessing: Bool = true
    public let containsTweening: Bool = true
    public let requiredSourceTrackIDs: [NSValue]?
    public let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    public let project: Project
    public let trackIDToClip: [CMPersistentTrackID: Clip]
    public let renderSize: CGSize
    public let bypassEffects: Bool
    public let isPreview: Bool

    public init(
        timeRange: CMTimeRange,
        requiredSourceTrackIDs: [CMPersistentTrackID],
        project: Project,
        trackIDToClip: [CMPersistentTrackID: Clip],
        renderSize: CGSize,
        bypassEffects: Bool = false,
        isPreview: Bool = false
    ) {
        self.timeRange = timeRange
        self.requiredSourceTrackIDs = requiredSourceTrackIDs.map { NSNumber(value: $0) }
        self.project = project
        self.trackIDToClip = trackIDToClip
        self.renderSize = renderSize
        self.bypassEffects = bypassEffects
        self.isPreview = isPreview
        super.init()
    }
}

// MARK: - Custom AVVideoCompositing (Metal + CoreImage Real-Time & Export Pipeline)

public final class AuracutVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let renderQueue = DispatchQueue(label: "com.auracut.compositor.render", qos: .userInteractive)
    private var renderContext: AVVideoCompositionRenderContext?
    private let renderEngine = MetalRenderEngine.shared
    private var imageCache: [String: CIImage] = [:]
    private var frameCounter: Int = 0
    private var lastPersonMask: CIImage?
    private var lastFacePoint: CGPoint?
    private var shouldCancelRequests: Bool = false
    private let cancelLock = NSLock()

    public func cancelAllPendingVideoCompositionRequests() {
        cancelLock.lock()
        shouldCancelRequests = true
        cancelLock.unlock()
        renderQueue.async { [weak self] in
            self?.cancelLock.lock()
            self?.shouldCancelRequests = false
            self?.cancelLock.unlock()
        }
    }

    private func cachedCIImage(for clip: Clip, projectId: UUID) -> CIImage? {
        guard let relPath = clip.activeMediaPath else { return nil }
        if let cached = imageCache[relPath] { return cached }
        guard let url = ProjectPersistenceManager.shared.resolveMediaURL(relativePath: relPath, projectId: projectId),
              let loaded = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else {
            return nil
        }
        if imageCache.count > 24 { imageCache.removeAll() }
        imageCache[relPath] = loaded
        return loaded
    }

    public var sourcePixelBufferAttributes: [String: any Sendable]? {
        [
            kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA],
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
    }

    public var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
    }

    public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderQueue.sync {
            self.renderContext = newRenderContext
        }
    }

    public func startRequest(_ asyncVideoCompositionRequest: AVAsynchronousVideoCompositionRequest) {
        renderQueue.async { [weak self] in
            guard let self else {
                asyncVideoCompositionRequest.finishCancelledRequest()
                return
            }
            self.cancelLock.lock()
            let cancelled = self.shouldCancelRequests
            self.cancelLock.unlock()
            if cancelled {
                asyncVideoCompositionRequest.finishCancelledRequest()
                return
            }
            guard let instruction = asyncVideoCompositionRequest.videoCompositionInstruction as? AuracutCompositionInstruction,
                  let outputBuffer = self.renderContext?.newPixelBuffer() else {
                asyncVideoCompositionRequest.finish(with: NSError(domain: "AuracutCompositor", code: -1))
                return
            }

            let compositionTime = CMTimeGetSeconds(asyncVideoCompositionRequest.compositionTime)
            let renderSize = instruction.renderSize
            let extent = CGRect(origin: .zero, size: renderSize)
            self.frameCounter &+= 1

            // Read latest live project state for zero-rebuild real-time preview!
            let (liveProject, bypass) = LiveRenderState.shared.snapshot(
                fallbackProject: instruction.project,
                fallbackBypass: instruction.bypassEffects,
                isPreview: instruction.isPreview
            )

            // Build quick lookup from clip ID -> latest live Clip parameters
            var liveClipByID: [UUID: Clip] = [:]
            for track in liveProject.tracks {
                for c in track.clips { liveClipByID[c.id] = c }
            }

            // Collect active source frames by trackID
            var primaryFrames: [(Clip, CIImage)] = []
            var overlayFrames: [(Clip, CIImage)] = []

            for (trackID, origClip) in instruction.trackIDToClip {
                let clip = liveClipByID[origClip.id] ?? origClip
                guard compositionTime >= clip.timelineStartTime - 0.02,
                      compositionTime <= clip.timelineEndTime + 0.02,
                      let pixelBuffer = asyncVideoCompositionRequest.sourceFrame(byTrackID: trackID) else {
                    continue
                }
                let rawCI = CIImage(cvPixelBuffer: pixelBuffer)
                if liveProject.tracks.first(where: { $0.kind == .primaryVideo })?.clips.contains(where: { $0.id == clip.id }) == true {
                    primaryFrames.append((clip, rawCI))
                } else {
                    overlayFrames.append((clip, rawCI))
                }
            }

            // Also include active static photo / freeze-frame clips on primary and overlay tracks
            for track in liveProject.tracks where !track.isHidden && (track.kind == .primaryVideo || track.kind == .overlay) {
                for clip in track.clips where clip.type == .image && compositionTime >= clip.timelineStartTime - 0.02 && compositionTime <= clip.timelineEndTime + 0.02 {
                    if let imgCI = self.cachedCIImage(for: clip, projectId: liveProject.id) {
                        if track.kind == .primaryVideo {
                            primaryFrames.append((clip, imgCI))
                        } else {
                            overlayFrames.append((clip, imgCI))
                        }
                    }
                }
            }

            // 1. Background canvas (solid, gradient, or Gaussian-blurred video)
            var canvas = self.renderEngine.renderBackground(
                liveProject.canvasBackground,
                renderSize: renderSize,
                primaryVideoImage: primaryFrames.first?.1
            )

            // 2. Primary video storyline (with Metal transition if two clips overlap)
            primaryFrames.sort { $0.0.timelineStartTime < $1.0.timelineStartTime }
            let runVisionThisFrame = (!instruction.isPreview) || (self.frameCounter % 3 == 0)

            if primaryFrames.count >= 2 {
                let (clipA, imgA) = primaryFrames[0]
                let (clipB, imgB) = primaryFrames[1]
                let processedA = self.renderEngine.processClipImage(imgA, clip: clipA, timelineTime: compositionTime, renderSize: renderSize, bypassEffects: bypass)
                let processedB = self.renderEngine.processClipImage(imgB, clip: clipB, timelineTime: compositionTime, renderSize: renderSize, bypassEffects: bypass)

                if !bypass, let transition = clipA.transitionOut, transition.type != .none {
                    let overlapStart = clipB.timelineStartTime
                    let overlapEnd = clipA.timelineEndTime
                    let span = max(0.05, overlapEnd - overlapStart)
                    let progress = Float(min(max((compositionTime - overlapStart) / span, 0.0), 1.0))
                    let transitioned = self.renderEngine.applyTransition(
                        from: processedA,
                        to: processedB,
                        type: transition.type,
                        progress: progress,
                        time: Float(compositionTime),
                        renderSize: renderSize
                    )
                    canvas = self.renderEngine.composite(foreground: transitioned, over: canvas, blendMode: .normal)
                } else {
                    canvas = self.renderEngine.composite(foreground: processedB, over: canvas, blendMode: .normal)
                }
            } else if let (clip, img) = primaryFrames.first {
                var personMask: CIImage?
                if !bypass && clip.aiBackgroundRemoval {
                    if runVisionThisFrame || self.lastPersonMask == nil {
                        self.lastPersonMask = VisionCutoutService.shared.segmentPersonSync(from: img)
                    }
                    personMask = self.lastPersonMask
                }
                let processed = self.renderEngine.processClipImage(
                    img,
                    clip: clip,
                    timelineTime: compositionTime,
                    renderSize: renderSize,
                    personMask: personMask,
                    bypassEffects: bypass
                )
                canvas = self.renderEngine.composite(foreground: processed, over: canvas, blendMode: clip.blendMode)
            }

            // 3. Overlay / PIP tracks
            for (clip, img) in overlayFrames {
                var personMask: CIImage?
                if !bypass && clip.aiBackgroundRemoval {
                    if runVisionThisFrame || self.lastPersonMask == nil {
                        self.lastPersonMask = VisionCutoutService.shared.segmentPersonSync(from: img)
                    }
                    personMask = self.lastPersonMask
                }
                let processed = self.renderEngine.processClipImage(
                    img,
                    clip: clip,
                    timelineTime: compositionTime,
                    renderSize: renderSize,
                    personMask: personMask,
                    bypassEffects: bypass
                )
                canvas = self.renderEngine.composite(foreground: processed, over: canvas, blendMode: clip.blendMode)
            }

            // 4. Global Adjustment Layers
            if !bypass {
                for track in liveProject.tracks where track.kind == .adjustment && !track.isHidden {
                    for clip in track.clips where compositionTime >= clip.timelineStartTime && compositionTime <= clip.timelineEndTime {
                        canvas = self.renderEngine.applyAdjustmentLayer(to: canvas, clip: clip, timelineTime: compositionTime)
                    }
                }
            }

            // 5. Text, Karaoke Captions & Face-Tracked Stickers
            var didDetectFace = false
            for track in liveProject.tracks where track.kind == .text && !track.isHidden {
                for clip in track.clips where compositionTime >= clip.timelineStartTime && compositionTime <= clip.timelineEndTime {
                    if clip.type == .sticker {
                        if clip.faceTracked && !didDetectFace, let primaryImg = primaryFrames.first?.1 {
                            if runVisionThisFrame || self.lastFacePoint == nil {
                                self.lastFacePoint = VisionCutoutService.shared.detectPrimaryFaceSync(in: primaryImg)
                            }
                            didDetectFace = true
                        }
                        if let stickerCI = self.renderEngine.renderStickerClip(
                            clip,
                            timelineTime: compositionTime,
                            renderSize: renderSize,
                            trackedFaceCenter: self.lastFacePoint
                        ) {
                            canvas = self.renderEngine.composite(foreground: stickerCI, over: canvas, blendMode: .normal)
                        }
                    } else if let textCI = self.renderEngine.renderTextClip(clip, timelineTime: compositionTime, renderSize: renderSize) {
                        canvas = self.renderEngine.composite(foreground: textCI, over: canvas, blendMode: .normal)
                    }
                }
            }

            self.renderEngine.ciContext.render(
                canvas.cropped(to: extent),
                to: outputBuffer,
                bounds: extent,
                colorSpace: CGColorSpaceCreateDeviceRGB()
            )
            asyncVideoCompositionRequest.finish(withComposedVideoFrame: outputBuffer)
        }
    }
}

// MARK: - Composition Build Result

public struct BuiltComposition: @unchecked Sendable {
    public let composition: AVMutableComposition
    public let videoComposition: AVMutableVideoComposition
    public let audioMix: AVMutableAudioMix
    public let duration: Double
    /// True when preview can bypass the custom compositor and use Apple's direct hardware `AVPlayerLayer` fast-path!
    public let canUseHardwarePassthrough: Bool
}

// MARK: - CompositionEngine

/// Builds `AVMutableComposition`, `AVMutableVideoComposition`, and `AVMutableAudioMix`
/// from a `Project` model, and provides offline reverse-clip and freeze-frame generation.
public actor CompositionEngine {
    public static let shared = CompositionEngine()
    private let persistence = ProjectPersistenceManager.shared

    public func buildComposition(
        for project: Project,
        baseHeight: Int = 1080,
        frameRate: Int? = nil,
        bypassEffects: Bool = false,
        isPreview: Bool = false
    ) async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        let fps = frameRate ?? project.frameRate
        let renderSize = project.aspectRatio.renderSize(baseHeight: baseHeight)

        var trackIDToClip: [CMPersistentTrackID: Clip] = [:]
        var audioInputParams: [AVMutableAudioMixInputParameters] = []

        // Collect voiceover / dialogue intervals for Audio Auto-Ducking
        let duckingWindows: [(start: Double, end: Double)] = project.tracks
            .filter { $0.kind == .audio && !$0.isMuted }
            .flatMap(\.clips)
            .filter { !$0.isMuted && $0.displayName.localizedCaseInsensitiveContains("voiceover") }
            .map { ($0.timelineStartTime, $0.timelineEndTime) }

        // Sort tracks by zIndex so lower tracks are inserted first
        let sortedTracks = project.tracks.sorted { $0.zIndex < $1.zIndex }

        for track in sortedTracks where !track.isHidden {
            switch track.kind {
            case .primaryVideo, .overlay:
                for clip in track.clips where clip.type == .video {
                    guard let url = persistence.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: project.id),
                          FileManager.default.fileExists(atPath: url.path) else {
                        continue
                    }
                    let asset = AVURLAsset(url: url)
                    guard let sourceVideoTrack = try? await asset.loadTracks(withMediaType: .video).first else {
                        continue
                    }

                    guard let compVideoTrack = composition.addMutableTrack(
                        withMediaType: .video,
                        preferredTrackID: kCMPersistentTrackID_Invalid
                    ) else { continue }

                    let sourceStart = CMTime(seconds: clip.sourceStartTime, preferredTimescale: 600)
                    let sourceDur = CMTime(seconds: clip.sourceTrimDuration, preferredTimescale: 600)
                    let sourceRange = CMTimeRange(start: sourceStart, duration: sourceDur)
                    let insertAt = CMTime(seconds: clip.timelineStartTime, preferredTimescale: 600)

                    try compVideoTrack.insertTimeRange(sourceRange, of: sourceVideoTrack, at: insertAt)
                    applySpeedMapping(to: compVideoTrack, clip: clip, insertAt: insertAt, sourceDur: sourceDur)

                    if let preferredTransform = try? await sourceVideoTrack.load(.preferredTransform) {
                        compVideoTrack.preferredTransform = preferredTransform
                    }

                    trackIDToClip[compVideoTrack.trackID] = clip

                    // Attach embedded audio if track & clip are not muted
                    if !track.isMuted && !clip.isMuted,
                       let sourceAudioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
                       let compAudioTrack = composition.addMutableTrack(
                           withMediaType: .audio,
                           preferredTrackID: kCMPersistentTrackID_Invalid
                       ) {
                        try? compAudioTrack.insertTimeRange(sourceRange, of: sourceAudioTrack, at: insertAt)
                        applySpeedMapping(to: compAudioTrack, clip: clip, insertAt: insertAt, sourceDur: sourceDur)
                        let params = makeAudioMixParameters(for: compAudioTrack, clip: clip, duckingWindows: duckingWindows)
                        audioInputParams.append(params)
                    }
                }

            case .audio:
                guard !track.isMuted else { continue }
                for clip in track.clips where !clip.isMuted {
                    guard let url = persistence.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: project.id),
                          FileManager.default.fileExists(atPath: url.path) else {
                        continue
                    }
                    let asset = AVURLAsset(url: url)
                    guard let sourceAudioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
                          let compAudioTrack = composition.addMutableTrack(
                              withMediaType: .audio,
                              preferredTrackID: kCMPersistentTrackID_Invalid
                          ) else { continue }

                    let sourceStart = CMTime(seconds: clip.sourceStartTime, preferredTimescale: 600)
                    let sourceDur = CMTime(seconds: clip.sourceTrimDuration, preferredTimescale: 600)
                    let insertAt = CMTime(seconds: clip.timelineStartTime, preferredTimescale: 600)

                    try? compAudioTrack.insertTimeRange(CMTimeRange(start: sourceStart, duration: sourceDur), of: sourceAudioTrack, at: insertAt)
                    applySpeedMapping(to: compAudioTrack, clip: clip, insertAt: insertAt, sourceDur: sourceDur)
                    let params = makeAudioMixParameters(for: compAudioTrack, clip: clip, duckingWindows: duckingWindows)
                    audioInputParams.append(params)
                }

            case .text, .adjustment:
                break
            }
        }

        // Photo-only / Text-only slideshow support: ensure at least one video track drives the compositor
        let targetDuration = max(0.1, max(project.duration, CMTimeGetSeconds(composition.duration)))
        var requiredTrackIDs = Array(trackIDToClip.keys)
        if requiredTrackIDs.isEmpty && project.duration > 0.05 {
            if let blankURL = try? await ensureBlankCanvasVideoURL() {
                let blankAsset = AVURLAsset(url: blankURL)
                if let blankSrcTrack = try? await blankAsset.loadTracks(withMediaType: .video).first,
                   let blankCompTrack = composition.addMutableTrack(
                       withMediaType: .video,
                       preferredTrackID: kCMPersistentTrackID_Invalid
                   ) {
                    let oneSec = CMTime(seconds: 1.0, preferredTimescale: 600)
                    try? blankCompTrack.insertTimeRange(CMTimeRange(start: .zero, duration: oneSec), of: blankSrcTrack, at: .zero)
                    blankCompTrack.scaleTimeRange(
                        CMTimeRange(start: .zero, duration: oneSec),
                        toDuration: CMTime(seconds: targetDuration, preferredTimescale: 600)
                    )
                    requiredTrackIDs.append(blankCompTrack.trackID)
                }
            }
        }

        let totalDuration = max(0.1, max(targetDuration, CMTimeGetSeconds(composition.duration)))
        let fullTimeRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: totalDuration, preferredTimescale: 600)
        )

        let videoComposition = AVMutableVideoComposition()
        videoComposition.customVideoCompositorClass = AuracutVideoCompositor.self
        videoComposition.renderSize = renderSize
        videoComposition.frameDuration = CMTime(value: 1, timescale: CMTimeScale(max(24, fps)))

        let instruction = AuracutCompositionInstruction(
            timeRange: fullTimeRange,
            requiredSourceTrackIDs: requiredTrackIDs,
            project: project,
            trackIDToClip: trackIDToClip,
            renderSize: renderSize,
            bypassEffects: bypassEffects,
            isPreview: isPreview
        )
        videoComposition.instructions = [instruction]

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = audioInputParams

        let passthrough = isPreview && Self.canUseHardwarePassthrough(project: project, bypassEffects: bypassEffects)

        return BuiltComposition(
            composition: composition,
            videoComposition: videoComposition,
            audioMix: audioMix,
            duration: totalDuration,
            canUseHardwarePassthrough: passthrough
        )
    }

    /// Returns `true` when the project has no active visual effects/overlays/text/photos/custom canvas,
    /// allowing `AVPlayerLayer` to decode & display directly via iOS VideoToolbox hardware at ~2% CPU!
    public static func canUseHardwarePassthrough(project: Project, bypassEffects: Bool) -> Bool {
        if project.canvasBackground.style != .solidColor { return false }
        for track in project.tracks where !track.isHidden {
            switch track.kind {
            case .overlay, .text, .adjustment:
                if !track.clips.isEmpty { return false }
            case .audio:
                continue
            case .primaryVideo:
                for clip in track.clips {
                    if clip.type != .video { return false }
                    if !bypassEffects {
                        if !clip.colorGrading.isNeutral { return false }
                        if clip.filterPresetId != nil { return false }
                        if clip.videoFX != .none { return false }
                        if clip.aiBackgroundRemoval || clip.chromaKey.enabled { return false }
                        if clip.mask.shape != .none { return false }
                        if clip.transitionOut != nil { return false }
                        if clip.animationIn != .none || clip.animationOut != .none { return false }
                    }
                    if clip.transform != .identity || !clip.crop.isNone || !clip.keyframes.isEmpty { return false }
                }
            }
        }
        return true
    }

    /// Applies constant speed or true piecewise speed ramping along the Bezier speed curve.
    private func applySpeedMapping(
        to track: AVMutableCompositionTrack,
        clip: Clip,
        insertAt: CMTime,
        sourceDur: CMTime
    ) {
        if clip.speedCurvePreset != .none && clip.speedCurvePoints.count >= 2 {
            let segments = 8
            let sorted = clip.speedCurvePoints.sorted { $0.position < $1.position }
            let totalSrc = CMTimeGetSeconds(sourceDur)
            let segSrc = totalSrc / Double(segments)
            var cursorSec = CMTimeGetSeconds(insertAt)

            for i in 0..<segments {
                let normMid = (Double(i) + 0.5) / Double(segments)
                let speed = sampleSpeedCurve(at: normMid, points: sorted)
                let segTargetDur = max(0.02, segSrc / max(0.1, speed))
                let range = CMTimeRange(
                    start: CMTime(seconds: cursorSec, preferredTimescale: 600),
                    duration: CMTime(seconds: segSrc, preferredTimescale: 600)
                )
                track.scaleTimeRange(range, toDuration: CMTime(seconds: segTargetDur, preferredTimescale: 600))
                cursorSec += segTargetDur
            }
        } else if abs(clip.speed - 1.0) > 0.005 {
            let scaledDuration = CMTime(seconds: clip.timelineDuration, preferredTimescale: 600)
            track.scaleTimeRange(CMTimeRange(start: insertAt, duration: sourceDur), toDuration: scaledDuration)
        }
    }

    private func sampleSpeedCurve(at normPos: Double, points: [SpeedControlPoint]) -> Double {
        guard !points.isEmpty else { return 1.0 }
        if normPos <= points[0].position { return points[0].speed }
        if normPos >= points[points.count - 1].position { return points[points.count - 1].speed }
        for i in 0..<(points.count - 1) {
            let a = points[i]
            let b = points[i + 1]
            if normPos >= a.position && normPos <= b.position {
                let t = (normPos - a.position) / max(1e-5, b.position - a.position)
                return a.speed + (b.speed - a.speed) * t
            }
        }
        return 1.0
    }

    /// Generates a tiny 1-second blank `.mov` once in Caches so photo-only slideshows play & export cleanly.
    private func ensureBlankCanvasVideoURL() async throws -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let url = caches.appendingPathComponent("auracut_blank_1s.mov")
        if FileManager.default.fileExists(atPath: url.path) {
            return url
        }

        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: 64,
                AVVideoHeightKey: 64
            ]
        )
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64
            ]
        )
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        var pb: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
        if let pb {
            for frame in 0..<30 {
                while !input.isReadyForMoreMediaData {
                    try await Task.sleep(nanoseconds: 2_000_000)
                }
                adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 30))
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    private func makeAudioMixParameters(
        for track: AVCompositionTrack,
        clip: Clip,
        duckingWindows: [(start: Double, end: Double)]
    ) -> AVMutableAudioMixInputParameters {
        let params = AVMutableAudioMixInputParameters(track: track)
        params.audioTimePitchAlgorithm = clip.preservePitch ? .timeDomain : .varispeed

        let clipStart = CMTime(seconds: clip.timelineStartTime, preferredTimescale: 600)
        let clipEnd = CMTime(seconds: clip.timelineEndTime, preferredTimescale: 600)
        let baseVol = Float(min(max(clip.volume, 0.0), 1.0))

        params.setVolume(baseVol, at: clipStart)

        if clip.fadeInDuration > 0.02 {
            let fadeInEnd = CMTime(seconds: min(clip.timelineEndTime, clip.timelineStartTime + clip.fadeInDuration), preferredTimescale: 600)
            params.setVolumeRamp(fromStartVolume: 0.0, toEndVolume: baseVol, timeRange: CMTimeRange(start: clipStart, end: fadeInEnd))
        }
        if clip.fadeOutDuration > 0.02 {
            let fadeOutStart = CMTime(seconds: max(clip.timelineStartTime, clip.timelineEndTime - clip.fadeOutDuration), preferredTimescale: 600)
            params.setVolumeRamp(fromStartVolume: baseVol, toEndVolume: 0.0, timeRange: CMTimeRange(start: fadeOutStart, end: clipEnd))
        }

        // Audio Auto-Ducking: dip music volume to 28% during voiceovers
        if clip.autoDuckingEnabled && !clip.displayName.localizedCaseInsensitiveContains("voiceover") {
            let duckVol = baseVol * 0.28
            for win in duckingWindows {
                let overlapStart = max(clip.timelineStartTime, win.start)
                let overlapEnd = min(clip.timelineEndTime, win.end)
                guard overlapEnd > overlapStart + 0.1 else { continue }
                let rampDur = min(0.25, (overlapEnd - overlapStart) * 0.25)
                let downRange = CMTimeRange(
                    start: CMTime(seconds: overlapStart, preferredTimescale: 600),
                    duration: CMTime(seconds: rampDur, preferredTimescale: 600)
                )
                let upRange = CMTimeRange(
                    start: CMTime(seconds: max(overlapStart, overlapEnd - rampDur), preferredTimescale: 600),
                    duration: CMTime(seconds: rampDur, preferredTimescale: 600)
                )
                params.setVolumeRamp(fromStartVolume: baseVol, toEndVolume: duckVol, timeRange: downRange)
                params.setVolumeRamp(fromStartVolume: duckVol, toEndVolume: baseVol, timeRange: upRange)
            }
        }

        // Apply volume keyframes as piecewise ramps
        let volKeyframes = clip.keyframes
            .filter { $0.property == .volume }
            .sorted { $0.timeOffset < $1.timeOffset }
        if volKeyframes.count >= 2 {
            for i in 0..<(volKeyframes.count - 1) {
                let k0 = volKeyframes[i]
                let k1 = volKeyframes[i + 1]
                let t0 = CMTime(seconds: clip.timelineStartTime + k0.timeOffset, preferredTimescale: 600)
                let t1 = CMTime(seconds: clip.timelineStartTime + k1.timeOffset, preferredTimescale: 600)
                params.setVolumeRamp(
                    fromStartVolume: Float(min(max(k0.value, 0.0), 1.0)),
                    toEndVolume: Float(min(max(k1.value, 0.0), 1.0)),
                    timeRange: CMTimeRange(start: t0, end: t1)
                )
            }
        }
        return params
    }

    // MARK: - Reverse Playback Generation (AVAssetReader / AVAssetWriter)

    public func generateReversedVideo(
        for clip: Clip,
        projectId: UUID
    ) async throws -> String {
        guard let sourceURL = persistence.resolveMediaURL(relativePath: clip.mediaRelativePath, projectId: projectId) else {
            throw NSError(domain: "CompositionEngine", code: 404, userInfo: [NSLocalizedDescriptionKey: "Source media missing"])
        }
        let asset = AVURLAsset(url: sourceURL)
        guard let videoTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw NSError(domain: "CompositionEngine", code: 400, userInfo: [NSLocalizedDescriptionKey: "No video track"])
        }

        let naturalSize = try await videoTrack.load(.naturalSize)
        let outputFilename = "rev_\(UUID().uuidString).mov"
        let outputURL = persistence.mediaDirectory(for: projectId).appendingPathComponent(outputFilename)

        let reader = try AVAssetReader(asset: asset)
        let readerOutput = AVAssetReaderTrackOutput(
            track: videoTrack,
            outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        reader.add(readerOutput)
        reader.startReading()

        var frames: [(CVPixelBuffer, CMTime)] = []
        while let sample = readerOutput.copyNextSampleBuffer() {
            if let buf = CMSampleBufferGetImageBuffer(sample) {
                let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                frames.append((buf, pts))
            }
        }
        guard !frames.isEmpty else {
            throw NSError(domain: "CompositionEngine", code: 500, userInfo: [NSLocalizedDescriptionKey: "No decodable frames"])
        }

        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mov)
        let writerInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(naturalSize.width),
                AVVideoHeightKey: Int(naturalSize.height)
            ]
        )
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: writerInput,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        writer.add(writerInput)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        let reversedBuffers = frames.map(\.0).reversed()
        let timestamps = frames.map(\.1)

        for (pixelBuffer, targetTime) in zip(reversedBuffers, timestamps) {
            while !writerInput.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            adaptor.append(pixelBuffer, withPresentationTime: targetTime)
        }

        writerInput.markAsFinished()
        await writer.finishWriting()
        return outputFilename
    }

    // MARK: - Freeze Frame Extraction

    public func extractFreezeFrame(
        from clip: Clip,
        at timelineTime: Double,
        projectId: UUID
    ) async throws -> String {
        guard let sourceURL = persistence.resolveMediaURL(relativePath: clip.activeMediaPath, projectId: projectId) else {
            throw NSError(domain: "CompositionEngine", code: 404, userInfo: [NSLocalizedDescriptionKey: "Source media missing"])
        }
        let localOffset = max(0.0, (timelineTime - clip.timelineStartTime) * clip.averageSpeed + clip.sourceStartTime)
        let asset = AVURLAsset(url: sourceURL)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let (cgImage, _) = try await generator.image(at: CMTime(seconds: localOffset, preferredTimescale: 600))
        let uiImage = UIImage(cgImage: cgImage)
        guard let pngData = uiImage.pngData() else {
            throw NSError(domain: "CompositionEngine", code: 500)
        }

        let filename = "freeze_\(UUID().uuidString).png"
        let destURL = persistence.mediaDirectory(for: projectId).appendingPathComponent(filename)
        try pngData.write(to: destURL, options: [.atomic])
        return filename
    }
}
