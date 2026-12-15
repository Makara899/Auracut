import Foundation
import AVFoundation
import CoreImage
import CoreVideo
import UIKit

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

    public init(
        timeRange: CMTimeRange,
        requiredSourceTrackIDs: [CMPersistentTrackID],
        project: Project,
        trackIDToClip: [CMPersistentTrackID: Clip],
        renderSize: CGSize
    ) {
        self.timeRange = timeRange
        self.requiredSourceTrackIDs = requiredSourceTrackIDs.map { NSNumber(value: $0) }
        self.project = project
        self.trackIDToClip = trackIDToClip
        self.renderSize = renderSize
        super.init()
    }
}

// MARK: - Custom AVVideoCompositing (Metal + CoreImage Real-Time & Export Pipeline)

public final class AuracutVideoCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let renderQueue = DispatchQueue(label: "com.auracut.compositor.render", qos: .userInteractive)
    private var renderContext: AVVideoCompositionRenderContext?
    private let renderEngine = MetalRenderEngine.shared
    private var imageCache: [String: CIImage] = [:]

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
            guard let instruction = asyncVideoCompositionRequest.videoCompositionInstruction as? AuracutCompositionInstruction,
                  let outputBuffer = self.renderContext?.newPixelBuffer() else {
                asyncVideoCompositionRequest.finish(with: NSError(domain: "AuracutCompositor", code: -1))
                return
            }

            let compositionTime = CMTimeGetSeconds(asyncVideoCompositionRequest.compositionTime)
            let renderSize = instruction.renderSize
            let extent = CGRect(origin: .zero, size: renderSize)

            // Collect active source frames by trackID
            var primaryFrames: [(Clip, CIImage)] = []
            var overlayFrames: [(Clip, CIImage)] = []

            for (trackID, clip) in instruction.trackIDToClip {
                guard compositionTime >= clip.timelineStartTime - 0.02,
                      compositionTime <= clip.timelineEndTime + 0.02,
                      let pixelBuffer = asyncVideoCompositionRequest.sourceFrame(byTrackID: trackID) else {
                    continue
                }
                let rawCI = CIImage(cvPixelBuffer: pixelBuffer)
                if instruction.project.tracks.first(where: { $0.kind == .primaryVideo })?.clips.contains(where: { $0.id == clip.id }) == true {
                    primaryFrames.append((clip, rawCI))
                } else {
                    overlayFrames.append((clip, rawCI))
                }
            }

            // Also include active static photo / freeze-frame clips on primary and overlay tracks
            for track in instruction.project.tracks where !track.isHidden && (track.kind == .primaryVideo || track.kind == .overlay) {
                for clip in track.clips where clip.type == .image && compositionTime >= clip.timelineStartTime - 0.02 && compositionTime <= clip.timelineEndTime + 0.02 {
                    if let imgCI = self.cachedCIImage(for: clip, projectId: instruction.project.id) {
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
                instruction.project.canvasBackground,
                renderSize: renderSize,
                primaryVideoImage: primaryFrames.first?.1
            )

            // 2. Primary video storyline (with Metal transition if two clips overlap)
            primaryFrames.sort { $0.0.timelineStartTime < $1.0.timelineStartTime }
            if primaryFrames.count >= 2 {
                let (clipA, imgA) = primaryFrames[0]
                let (clipB, imgB) = primaryFrames[1]
                let processedA = self.renderEngine.processClipImage(imgA, clip: clipA, timelineTime: compositionTime, renderSize: renderSize)
                let processedB = self.renderEngine.processClipImage(imgB, clip: clipB, timelineTime: compositionTime, renderSize: renderSize)

                if let transition = clipA.transitionOut, transition.type != .none {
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
                if clip.aiBackgroundRemoval {
                    personMask = VisionCutoutService.shared.segmentPersonSync(from: img)
                }
                let processed = self.renderEngine.processClipImage(
                    img,
                    clip: clip,
                    timelineTime: compositionTime,
                    renderSize: renderSize,
                    personMask: personMask
                )
                canvas = self.renderEngine.composite(foreground: processed, over: canvas, blendMode: clip.blendMode)
            }

            // 3. Overlay / PIP tracks
            for (clip, img) in overlayFrames {
                var personMask: CIImage?
                if clip.aiBackgroundRemoval {
                    personMask = VisionCutoutService.shared.segmentPersonSync(from: img)
                }
                let processed = self.renderEngine.processClipImage(
                    img,
                    clip: clip,
                    timelineTime: compositionTime,
                    renderSize: renderSize,
                    personMask: personMask
                )
                canvas = self.renderEngine.composite(foreground: processed, over: canvas, blendMode: clip.blendMode)
            }

            // 4. Global Adjustment Layers
            for track in instruction.project.tracks where track.kind == .adjustment && !track.isHidden {
                for clip in track.clips where compositionTime >= clip.timelineStartTime && compositionTime <= clip.timelineEndTime {
                    canvas = self.renderEngine.applyAdjustmentLayer(to: canvas, clip: clip, timelineTime: compositionTime)
                }
            }

            // 5. Text & Caption Overlays
            for track in instruction.project.tracks where track.kind == .text && !track.isHidden {
                for clip in track.clips where compositionTime >= clip.timelineStartTime && compositionTime <= clip.timelineEndTime {
                    if let textCI = self.renderEngine.renderTextClip(clip, timelineTime: compositionTime, renderSize: renderSize) {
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
        frameRate: Int? = nil
    ) async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        let fps = frameRate ?? project.frameRate
        let renderSize = project.aspectRatio.renderSize(baseHeight: baseHeight)

        var trackIDToClip: [CMPersistentTrackID: Clip] = [:]
        var audioInputParams: [AVMutableAudioMixInputParameters] = []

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

                    // Apply speed / speed curve time scaling
                    let scaledDuration = CMTime(seconds: clip.timelineDuration, preferredTimescale: 600)
                    let insertedRange = CMTimeRange(start: insertAt, duration: sourceDur)
                    if abs(clip.averageSpeed - 1.0) > 0.005 {
                        compVideoTrack.scaleTimeRange(insertedRange, toDuration: scaledDuration)
                    }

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
                        if abs(clip.averageSpeed - 1.0) > 0.005 {
                            compAudioTrack.scaleTimeRange(insertedRange, toDuration: scaledDuration)
                        }
                        let params = makeAudioMixParameters(for: compAudioTrack, clip: clip)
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
                    if abs(clip.averageSpeed - 1.0) > 0.005 {
                        let scaledDuration = CMTime(seconds: clip.timelineDuration, preferredTimescale: 600)
                        compAudioTrack.scaleTimeRange(CMTimeRange(start: insertAt, duration: sourceDur), toDuration: scaledDuration)
                    }
                    let params = makeAudioMixParameters(for: compAudioTrack, clip: clip)
                    audioInputParams.append(params)
                }

            case .text, .adjustment:
                break
            }
        }

        let totalDuration = max(0.1, max(project.duration, CMTimeGetSeconds(composition.duration)))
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
            requiredSourceTrackIDs: Array(trackIDToClip.keys),
            project: project,
            trackIDToClip: trackIDToClip,
            renderSize: renderSize
        )
        videoComposition.instructions = [instruction]

        let audioMix = AVMutableAudioMix()
        audioMix.inputParameters = audioInputParams

        return BuiltComposition(
            composition: composition,
            videoComposition: videoComposition,
            audioMix: audioMix,
            duration: totalDuration
        )
    }

    private func makeAudioMixParameters(for track: AVCompositionTrack, clip: Clip) -> AVMutableAudioMixInputParameters {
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
