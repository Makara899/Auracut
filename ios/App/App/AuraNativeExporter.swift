import Foundation
import AVFoundation
import CoreImage
import Photos
import UIKit
import Capacitor

// MARK: - Export spec shared with the compositor

/// Display geometry and animation for a single video track.
struct AuraVideoSpec {
    let trackID: CMPersistentTrackID
    /// Size after `preferredTransform` (portrait clips arrive rotated).
    let displaySize: CGSize
    let preferredTransform: CGAffineTransform
    let fit: String
    let timelineStart: Double
    let timelineDuration: Double
    let transform: [String: Any]
    let keyframes: [[String: Any]]
    let filter: [String: Any]
    let chroma: [String: Any]
    let blend: String
    let isPIP: Bool
    /// Incoming transition, applied over the first half of the clip.
    let transition: (type: String, duration: Double)?

    var end: Double { timelineStart + timelineDuration }
}

/// Rasterized text / sticker layer with its own motion.
struct AuraTextSpec {
    let image: CIImage
    let start: Double
    let duration: Double
    let transform: [String: Any]
    let keyframes: [[String: Any]]
    let animIn: [String: Any]
    let animOut: [String: Any]
}

/// Process-wide hand-off between the plugin and `AuraCompositor`, which
/// AVFoundation instantiates itself and therefore cannot receive arguments.
final class AuraSpecStore {
    static let shared = AuraSpecStore()

    private let lock = NSLock()
    private var size: CGSize = .zero
    private var video: [AuraVideoSpec] = []
    private var text: [AuraTextSpec] = []

    func configure(size: CGSize, video: [AuraVideoSpec], text: [AuraTextSpec]) {
        lock.lock()
        defer { lock.unlock() }
        self.size = size
        self.video = video
        self.text = text
    }

    func snapshot() -> (size: CGSize, video: [AuraVideoSpec], text: [AuraTextSpec]) {
        lock.lock()
        defer { lock.unlock() }
        return (size, video, text)
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        size = .zero
        video = []
        text = []
    }
}

// MARK: - Plugin

/// AuraNativeExporter
///
/// Hardware-accelerated timeline renderer for AuraCut. Builds an
/// `AVMutableComposition` from the editor's JSON graph, composites video and
/// PIP tracks through a Core Image `AVVideoCompositing` subclass (geometry,
/// keyframes, blend modes, colour grading, chroma key, transitions), draws text
/// and sticker layers, mixes audio with `AVAudioMix`, exports MP4 (H.264 or
/// HEVC), then saves to Photos with native haptics.
@objc(AuraNativeExporterPlugin)
public class AuraNativeExporterPlugin: CAPPlugin {

    private let workQueue = DispatchQueue(label: "com.makara.auracut.export", qos: .userInitiated)
    private var activeExport: AVAssetExportSession?
    private var cancelRequested = false

    // MARK: Bridge

    @objc func exportTimeline(_ call: CAPPluginCall) {
        let raw = call.getObject("timeline") ?? call.options
        guard let payload = raw as? [String: Any] else {
            call.reject("Missing timeline payload")
            return
        }
        guard let width = Double(payload["width"] ?? 0), let height = Double(payload["height"] ?? 0),
              width > 0, height > 0 else {
            call.reject("Timeline is missing width/height")
            return
        }
        let duration = Double(payload["duration"] ?? 0)
        let clips = payload["clips"] as? [[String: Any]] ?? []
        guard duration > 0.05, !clips.isEmpty else {
            call.reject("Timeline has no clips or zero duration")
            return
        }

        let fps = Int(Double(payload["fps"] ?? 60))
        let codec = (payload["codec"] as? String)?.lowercased() == "hevc" ? "hevc" : "h264"
        let bitrate = Int(Double(payload["bitrate"] ?? 20_000_000))

        cancelRequested = false
        call.keepAlive()

        workQueue.async { [weak self] in
            guard let self = self else { return }
            do {
                let url = try self.render(
                    payload: payload,
                    size: CGSize(width: width, height: height),
                    fps: fps,
                    duration: duration,
                    codec: codec,
                    bitrate: bitrate,
                    clips: clips,
                    progress: { pct, stage in
                        self.notifyListeners("exportProgress", data: ["progress": pct, "stage": stage])
                    }
                )
                call.resolve([
                    "filePath": url.path,
                    "uri": url.absoluteString,
                    "width": Int(width),
                    "height": Int(height),
                    "duration": duration,
                ])
                DispatchQueue.main.async {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            } catch {
                call.reject(self.cancelRequested ? "Export cancelled"
                                               : "Export failed: \(error.localizedDescription)")
            }
        }
    }

    @objc func cancelExport(_ call: CAPPluginCall) {
        cancelRequested = true
        activeExport?.cancelExport()
        call.resolve(["cancelled": true])
    }

    @objc func saveToCameraRoll(_ call: CAPPluginCall) {
        guard let path = call.getString("filePath"), !path.isEmpty else {
            call.reject("Missing filePath")
            return
        }
        let url = fileURL(from: path)
        guard FileManager.default.fileExists(atPath: url.path) else {
            call.reject("File does not exist at \(url.path)")
            return
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                call.reject("Photo library permission denied")
                return
            }
            PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            } completionHandler: { success, error in
                DispatchQueue.main.async {
                    if success {
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        call.resolve(["saved": true])
                    } else {
                        call.reject("Photos save failed: \(error?.localizedDescription ?? "unknown error")")
                    }
                }
            }
        }
    }

    @objc func haptic(_ call: CAPPluginCall) {
        let style = (call.getString("style") ?? "medium").lowercased()
        DispatchQueue.main.async {
            switch style {
            case "light": UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case "heavy": UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
            default:      UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
        }
        call.resolve()
    }

    // MARK: Render

    private struct RenderError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Audio parameters collected in composition order.
    private struct AudioParam {
        let trackID: CMPersistentTrackID
        var volume: Float
        var fadeIn: Double
        var fadeOut: Double
        var start: Double
        var duration: Double
        var muted: Bool
    }

    private func render(
        payload: [String: Any],
        size: CGSize,
        fps: Int,
        duration: Double,
        codec: String,
        bitrate: Int,
        clips: [[String: Any]],
        progress: @escaping (Int, String) -> Void
    ) throws -> URL {

        let timescale = CMTimeScale(max(24, fps))
        progress(2, "Building composition")

        let composition = AVMutableComposition()
        guard let mainTrack = composition.addMutableTrack(
            withMediaType: .video,
            preferredTrackID: kCMPersistentTrackID_Invalid
        ) else {
            throw RenderError(message: "Could not create the main video track")
        }

        let mainClips = clips
            .filter { ($0["track"] as? String) == "main" }
            .sorted { num($0["start"]) < num($1["start"]) }
        let pipClips = clips
            .filter { ($0["track"] as? String) == "overlay" }
            .sorted { num($0["start"]) < num($1["start"]) }
        guard !mainClips.isEmpty else {
            throw RenderError(message: "The main track has no clips")
        }

        progress(6, "Loading media")
        var videoSpecs: [AuraVideoSpec] = []
        var audioParams: [AudioParam] = []
        var cursor = CMTime.zero

        // ── main video track (always starts at zero) ──
        for (index, clip) in mainClips.enumerated() {
            guard let url = clipURL(clip), let asset = loadAsset(url),
                  let srcVideo = asset.tracks(withMediaType: .video).first else {
                throw RenderError(message: "Clip \(index) has no resolvable video")
            }

            let clipDur = max(0.05, num(clip["duration"]))
            let sourceStart = max(0, num(clip["sourceStart"]))
            let rate = max(0.05, num(clip["speed"], fallback: 1))
            let wanted = CMTime(seconds: clipDur * rate, preferredTimescale: timescale)
            let available = srcVideo.timeRange.duration
            let insertDur = available.isNumeric && available.seconds > 0
                ? timeMin(wanted, available)
                : wanted
            let range = CMTimeRange(
                start: CMTime(seconds: sourceStart, preferredTimescale: timescale),
                duration: insertDur
            )

            do {
                try mainTrack.insertTimeRange(range, of: srcVideo, at: cursor)
            } catch {
                throw RenderError(message: "Inserting clip \(index) failed: \(error.localizedDescription)")
            }

            let targetDur = CMTime(seconds: clipDur, preferredTimescale: timescale)
            if abs(rate - 1) > 0.001 {
                mainTrack.scaleTimeRange(
                    CMTimeRange(start: cursor, duration: insertDur),
                    toDuration: targetDur
                )
            }

            if let srcAudio = asset.tracks(withMediaType: .audio).first,
               let audioTrack = composition.addMutableTrack(
                   withMediaType: .audio,
                   preferredTrackID: kCMPersistentTrackID_Invalid
               ) {
                try? audioTrack.insertTimeRange(range, of: srcAudio, at: cursor)
                if abs(rate - 1) > 0.001 {
                    audioTrack.scaleTimeRange(
                        CMTimeRange(start: cursor, duration: insertDur),
                        toDuration: targetDur
                    )
                }
                audioParams.append(AudioParam(
                    trackID: audioTrack.trackID,
                    volume: Float(num(clip["volume"], fallback: 1)),
                    fadeIn: num(clip["fadeIn"]),
                    fadeOut: num(clip["fadeOut"]),
                    start: cursor.seconds,
                    duration: clipDur,
                    muted: num(clip["muted"]) > 0.5
                ))
            }

            let display = displaySize(of: srcVideo)
            videoSpecs.append(AuraVideoSpec(
                trackID: mainTrack.trackID,
                displaySize: display.size,
                preferredTransform: display.transform,
                fit: "cover",
                timelineStart: cursor.seconds,
                timelineDuration: clipDur,
                transform: clip["transform"] as? [String: Any] ?? [:],
                keyframes: clip["keyframes"] as? [[String: Any]] ?? [],
                filter: clip["filter"] as? [String: Any] ?? [:],
                chroma: clip["chroma"] as? [String: Any] ?? [:],
                blend: (clip["blend"] as? String) ?? "normal",
                isPIP: false,
                transition: transitionSpec(clip["transitionIn"])
            ))

            cursor = cursor + targetDur
            progress(6 + Int((Double(index + 1) / Double(mainClips.count)) * 12),
                     "Compositing clip \(index + 1)")
        }
        _ = timescale

        // ── PIP / overlay tracks ──
        for clip in pipClips {
            guard let url = clipURL(clip), let asset = loadAsset(url),
                  let src = asset.tracks(withMediaType: .video).first,
                  src.naturalSize.width > 0,
                  let pipTrack = composition.addMutableTrack(
                      withMediaType: .video,
                      preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else { continue }

            let start = max(0, num(clip["start"]))
            let clipDur = max(0.05, num(clip["duration"]))
            let sourceStart = max(0, num(clip["sourceStart"]))
            let range = CMTimeRange(
                start: CMTime(seconds: sourceStart, preferredTimescale: timescale),
                duration: timeMin(CMTime(seconds: clipDur, preferredTimescale: timescale),
                                  src.timeRange.duration)
            )
            let at = CMTime(seconds: start, preferredTimescale: timescale)
            try? pipTrack.insertTimeRange(range, of: src, at: at)

            if let srcAudio = asset.tracks(withMediaType: .audio).first,
               let audioTrack = composition.addMutableTrack(
                   withMediaType: .audio,
                   preferredTrackID: kCMPersistentTrackID_Invalid
               ) {
                try? audioTrack.insertTimeRange(range, of: srcAudio, at: at)
                audioParams.append(AudioParam(
                    trackID: audioTrack.trackID,
                    volume: Float(num(clip["volume"], fallback: 0)),
                    fadeIn: num(clip["fadeIn"]),
                    fadeOut: num(clip["fadeOut"]),
                    start: start,
                    duration: clipDur,
                    muted: num(clip["muted"]) > 0.5
                ))
            }

            let display = displaySize(of: src)
            videoSpecs.append(AuraVideoSpec(
                trackID: pipTrack.trackID,
                displaySize: display.size,
                preferredTransform: display.transform,
                fit: "contain",
                timelineStart: start,
                timelineDuration: clipDur,
                transform: clip["transform"] as? [String: Any] ?? [:],
                keyframes: clip["keyframes"] as? [[String: Any]] ?? [],
                filter: clip["filter"] as? [String: Any] ?? [:],
                chroma: clip["chroma"] as? [String: Any] ?? [:],
                blend: (clip["blend"] as? String) ?? "normal",
                isPIP: true,
                transition: nil
            ))
        }

        // ── music / voiceover tracks from the audio lane ──
        progress(18, "Loading audio")
        for entry in payload["audioTracks"] as? [[String: Any]] ?? [] {
            guard let raw = entry["url"] as? String, !raw.isEmpty,
                  let url = clipURL(["url": raw]), let asset = loadAsset(url),
                  let srcAudio = asset.tracks(withMediaType: .audio).first,
                  let audioTrack = composition.addMutableTrack(
                      withMediaType: .audio,
                      preferredTrackID: kCMPersistentTrackID_Invalid
                  ) else { continue }

            let start = max(0, num(entry["start"]))
            let clipDur = max(0.05, num(entry["duration"]))
            let sourceStart = max(0, num(entry["sourceStart"]))
            let range = CMTimeRange(
                start: CMTime(seconds: sourceStart, preferredTimescale: timescale),
                duration: timeMin(CMTime(seconds: clipDur, preferredTimescale: timescale),
                                  srcAudio.timeRange.duration)
            )
            let at = CMTime(seconds: start, preferredTimescale: timescale)
            try? audioTrack.insertTimeRange(range, of: srcAudio, at: at)

            audioParams.append(AudioParam(
                trackID: audioTrack.trackID,
                volume: Float(num(entry["volume"], fallback: 1)),
                fadeIn: num(entry["fadeIn"]),
                fadeOut: num(entry["fadeOut"]),
                start: start,
                duration: clipDur,
                muted: num(entry["muted"]) > 0.5
            ))
        }

        // ── text / sticker layers ──
        progress(21, "Rasterising text")
        var textSpecs: [AuraTextSpec] = []
        for entry in payload["textLayers"] as? [[String: Any]] ?? [] {
            guard let b64 = entry["pngBase64"] as? String,
                  let raw = Data(base64Encoded: b64),
                  let image = CIImage(data: raw, options: [.applyOrientationProperty: true]) else { continue }
            textSpecs.append(AuraTextSpec(
                image: image,
                start: max(0, num(entry["start"])),
                duration: max(0.05, num(entry["duration"], fallback: 3)),
                transform: entry["transform"] as? [String: Any] ?? [:],
                keyframes: entry["keyframes"] as? [[String: Any]] ?? [],
                animIn: entry["animIn"] as? [String: Any] ?? [:],
                animOut: entry["animOut"] as? [String: Any] ?? [:]
            ))
        }

        AuraSpecStore.shared.configure(size: size, video: videoSpecs, text: textSpecs)

        // ── video composition ──
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = size
        videoComposition.frameDuration = CMTime(value: 1, timescale: timescale)
        videoComposition.customVideoCompositorClass = AuraCompositor.self

        // A custom compositor only receives frames for tracks listed in a layer
        // instruction, so every track is referenced here; geometry itself is
        // applied by AuraCompositor from the spec store.
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(
            start: .zero,
            duration: CMTime(seconds: duration, preferredTimescale: timescale)
        )
        instruction.enablePostProcessing = false

        var layerInstructions: [AVVideoCompositionLayerInstruction] = []
        for spec in videoSpecs {
            guard let track = composition.track(withTrackID: spec.trackID) else { continue }
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layer.setOpacity(1, at: .zero)
            layerInstructions.append(layer)
        }
        instruction.layerInstructions = layerInstructions
        videoComposition.instructions = [instruction]

        // ── audio mix ──
        progress(24, "Mixing audio")
        let audioMix = buildAudioMix(
            params: audioParams,
            composition: composition,
            master: Float(num(payload["masterVolume"], fallback: 1))
        )

        // ── export ──
        progress(28, "Starting hardware encoder")
        let output = FileManager.default.temporaryDirectory
            .appendingPathComponent("AuraCut-\(UUID().uuidString).mp4")
        try? FileManager.default.removeItem(at: output)

        let preset = codec == "hevc"
            ? AVAssetExportPresetHEVCHighestQuality
            : AVAssetExportPresetHighestQuality
        guard let exporter = AVAssetExportSession(asset: composition, presetName: preset) else {
            AuraSpecStore.shared.clear()
            throw RenderError(message: "Could not create AVAssetExportSession")
        }

        activeExport = exporter
        exporter.outputURL = output
        exporter.outputFileType = .mp4
        exporter.videoComposition = videoComposition
        exporter.audioMix = audioMix
        exporter.shouldOptimizeForNetworkUse = true
        exporter.fileLengthLimit = Int64(bitrate) * Int64(max(1, duration)) / 8

        let timer = DispatchSource.makeTimerSource(queue: workQueue)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler {
            let mapped = 30 + Int(exporter.progress * 66)
            progress(Swift.min(97, mapped), "Encoding \(Int(exporter.progress * 100))%")
        }
        timer.resume()

        let wait = DispatchSemaphore(value: 0)
        var failure: Error?
        exporter.exportAsynchronously {
            failure = exporter.error
            wait.signal()
        }
        wait.wait()
        timer.cancel()
        activeExport = nil
        AuraSpecStore.shared.clear()

        if cancelRequested || exporter.status == .cancelled {
            try? FileManager.default.removeItem(at: output)
            throw RenderError(message: "Export cancelled")
        }
        if exporter.status != .completed {
            try? FileManager.default.removeItem(at: output)
            throw RenderError(message: failure?.localizedDescription
                ?? "Export finished with status \(exporter.status.rawValue)")
        }

        progress(100, "Export complete")
        return output
    }

    // MARK: Audio mix

    private func buildAudioMix(
        params: [AudioParam],
        composition: AVMutableComposition,
        master: Float
    ) -> AVAudioMix? {
        guard !params.isEmpty else { return nil }
        let mix = AVMutableAudioMix()
        var inputs: [AVMutableAudioMixInputParameters] = []

        for param in params {
            guard let track = composition.track(withTrackID: param.trackID) else { continue }
            let p = AVMutableAudioMixInputParameters(track: track)
            let target = param.muted ? 0 : max(0, min(2, param.volume)) * master
            let t0 = CMTime(seconds: param.start, preferredTimescale: 600)
            let tEnd = CMTime(seconds: param.start + param.duration, preferredTimescale: 600)

            if param.fadeIn > 0.01 {
                p.setVolumeRamp(
                    fromStartVolume: 0,
                    toEndVolume: target,
                    timeRange: CMTimeRange(
                        start: t0,
                        duration: CMTime(seconds: param.fadeIn, preferredTimescale: 600)
                    )
                )
            } else {
                p.setVolume(0, at: .zero)
                p.setVolume(target, at: t0)
            }

            if param.fadeOut > 0.01 {
                p.setVolumeRamp(
                    fromStartVolume: target,
                    toEndVolume: 0,
                    timeRange: CMTimeRange(
                        start: CMTime(seconds: max(param.start, param.start + param.duration - param.fadeOut),
                                      preferredTimescale: 600),
                        duration: CMTime(seconds: param.fadeOut, preferredTimescale: 600)
                    )
                )
            } else {
                p.setVolume(target, at: tEnd)
                p.setVolume(0, at: .positiveInfinity)
            }

            inputs.append(p)
        }

        mix.inputParameters = inputs
        return mix
    }

    // MARK: Media helpers

    /// Applies the track's `preferredTransform` so portrait clips are not
    /// squeezed into the render rect sideways.
    private func displaySize(of track: AVAssetTrack) -> (size: CGSize, transform: CGAffineTransform) {
        let natural = track.naturalSize
        let t = track.preferredTransform
        let rect = CGRect(origin: .zero, size: natural).applying(t)
        let size = CGSize(width: abs(rect.width), height: abs(rect.height))
        if size.width < 1 || size.height < 1 {
            return (natural, .identity)
        }
        return (size, t)
    }

    private func clipURL(_ clip: [String: Any]) -> URL? {
        guard let raw = clip["url"] as? String, !raw.isEmpty else { return nil }
        if raw.hasPrefix("file://"), let url = URL(string: raw) { return url }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
        if let url = URL(string: raw), url.scheme != nil { return url }
        return URL(fileURLWithPath: raw)
    }

    private func loadAsset(_ url: URL) -> AVURLAsset? {
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let group = DispatchGroup()
        group.enter()
        asset.loadValuesAsynchronously(forKeys: ["tracks", "duration"]) { group.leave() }
        group.wait()
        return asset
    }

    private func fileURL(from path: String) -> URL {
        if path.hasPrefix("file://"), let url = URL(string: path) { return url }
        return URL(fileURLWithPath: path)
    }

    private func transitionSpec(_ any: Any?) -> (type: String, duration: Double)? {
        guard let t = any as? [String: Any],
              let type = t["type"] as? String, type != "none" else { return nil }
        return (type, max(0.2, num(t["duration"], fallback: 0.5)))
    }

    /// Lenient numeric coercion — JSON arrives as NSNumber, occasionally String.
    private func num(_ any: Any?, fallback: Double = 0) -> Double {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String, let d = Double(s) { return d }
        return fallback
    }
}

// MARK: - Compositor

/// Composites each frame end to end: per-track geometry with keyframes, blend
/// modes, Core Image grading, chroma key, transitions, then text / sticker
/// layers sorted by their animation state.
public final class AuraCompositor: NSObject, AVVideoCompositing {

    public var sourcePixelBufferAttributes: [String: Any]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]
    public var requiredPixelBufferAttributesForRenderContext: [String: Any] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]

    private var renderContext: AVVideoCompositionRenderContext?
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: true])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var cubeCache: [String: Data] = [:]
    private let cubeLock = NSLock()

    public func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {
        renderContext = newRenderContext
    }

    public func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        let time = request.compositionTime.seconds
        let (renderSize, videoSpecs, textSpecs) = AuraSpecStore.shared.snapshot()

        guard let context = renderContext, let destination = context.newPixelBuffer() else {
            request.finish(with: NSError(domain: "AuraCut", code: -1,
                                         userInfo: [NSLocalizedDescriptionKey: "No render context"]))
            return
        }

        let canvas = CGRect(origin: .zero, size: renderSize)
        var frame = CIImage(color: CIColor(red: 0.035, green: 0.035, blue: 0.051)).cropped(to: canvas)

        // Main clips first, PIP layers after.
        for spec in videoSpecs.sorted(by: { ($0.isPIP ? 1 : 0) < ($1.isPIP ? 1 : 0) }) {
            guard time >= spec.timelineStart - 0.0001, time <= spec.end + 0.0001,
                  let source = request.sourceFrame(byTrackID: spec.trackID) else { continue }

            let local = max(0, time - spec.timelineStart)
            var image = CIImage(cvPixelBuffer: source).transformed(by: spec.preferredTransform)

            // transition progress for the incoming clip
            var transitionAlpha = 1.0
            if let tr = spec.transition, tr.duration > 0.02, local < tr.duration / 2 {
                transitionAlpha = max(0, min(1, (local + tr.duration / 2) / tr.duration))
            }

            let state = keyState(transform: spec.transform, keyframes: spec.keyframes, at: local)
            let fit = fitScale(displaySize: spec.displaySize, render: renderSize, mode: spec.fit)
            let scale = fit * state.scale
            let w = spec.displaySize.width * scale
            let h = spec.displaySize.height * scale
            let cx = renderSize.width / 2 + state.x * renderSize.width
            let cy = renderSize.height / 2 + state.y * renderSize.height

            image = image
                .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                .transformed(by: CGAffineTransform(rotationAngle: CGFloat(state.rot) * .pi / 180))
                .transformed(by: CGAffineTransform(translationX: cx - w / 2, y: cy - h / 2))

            if let chroma = applyChroma(image, spec: spec) { image = chroma }
            image = applyGrade(image, filter: spec.filter)

            let alpha = max(0, min(1, state.opacity * transitionAlpha))
            if alpha < 0.999 { image = image.applyingOpacity(alpha) }

            frame = composite(base: frame, layer: image, mode: spec.blend)
        }

        // Text / sticker layers, back to front by start time.
        for spec in textSpecs.sorted(by: { $0.start < $1.start }) {
            let local = time - spec.start
            guard local >= -0.0001, local <= spec.duration + 0.0001 else { continue }

            let state = keyState(transform: spec.transform, keyframes: spec.keyframes, at: local)
            let anim = animationAlpha(spec: spec, local: local, duration: spec.duration)
            let alpha = max(0, min(1, state.opacity * anim.opacity))
            guard alpha > 0.002 else { continue }

            let scale = state.scale * anim.scale
            let cx = renderSize.width / 2 + state.x * renderSize.width
            let cy = renderSize.height / 2 + state.y * renderSize.height
            let w = renderSize.width * scale
            let h = renderSize.height * scale

            var layer = spec.image
                .transformed(by: CGAffineTransform(scaleX: w / max(1, spec.image.extent.width),
                                                   y: h / max(1, spec.image.extent.height)))
                .transformed(by: CGAffineTransform(rotationAngle: CGFloat(state.rot) * .pi / 180))
                .transformed(by: CGAffineTransform(translationX: cx - w / 2, y: cy - h / 2))
                .applyingOpacity(alpha)

            frame = composite(base: frame, layer: layer, mode: "normal")
        }

        ciContext.render(frame, to: destination, bounds: canvas, colorSpace: colorSpace)
        request.finish(withComposedVideoFrame: destination)
    }

    // MARK: Geometry

    private func fitScale(displaySize: CGSize, render: CGSize, mode: String) -> Double {
        let sw = render.width / max(1, displaySize.width)
        let sh = render.height / max(1, displaySize.height)
        return Double(mode == "contain" ? Swift.min(sw, sh) : Swift.max(sw, sh))
    }

    // MARK: Blend

    private func composite(base: CIImage, layer: CIImage, mode: String) -> CIImage {
        switch mode {
        case "multiply":
            return layer.applyingFilter("CIMultiplyBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: base])
                .cropped(to: base.extent)
        case "screen":
            return layer.applyingFilter("CIScreenBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: base])
                .cropped(to: base.extent)
        case "overlay":
            return layer.applyingFilter("CIOverlayBlendMode",
                                        parameters: [kCIInputBackgroundImageKey: base])
                .cropped(to: base.extent)
        default:
            return layer.composited(over: base)
        }
    }

    // MARK: Grade

    private func applyGrade(_ image: CIImage, filter: [String: Any]) -> CIImage {
        guard !filter.isEmpty else { return image }
        var out = image

        let brightness = num(filter["brightness"])
        let contrast = num(filter["contrast"], fallback: 1)
        let saturation = num(filter["saturation"], fallback: 1)
        let exposure = num(filter["exposure"])
        let vignette = num(filter["vignette"])
        let temp = num(filter["temp"])

        if abs(brightness) > 0.001 || abs(contrast - 1) > 0.001 || abs(saturation - 1) > 0.001 {
            out = out.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: brightness,
                kCIInputContrastKey: contrast,
                kCIInputSaturationKey: saturation,
            ])
        }
        if abs(exposure) > 0.001 {
            out = out.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: exposure])
        }
        if abs(temp) > 0.001 {
            out = out.applyingFilter("CITemperatureAndTint", parameters: [
                "inputNeutral": CIVector(x: 6500 + temp * 2000, y: 0),
                "inputTargetNeutral": CIVector(x: 6500, y: 0),
            ])
        }
        if vignette > 0.001 {
            out = out.applyingFilter("CIVignette", parameters: [
                kCIInputIntensityKey: vignette * 2,
                kCIInputRadiusKey: Double(Swift.min(out.extent.width, out.extent.height)) * 0.55,
            ])
        }
        return out
    }

    // MARK: Chroma key

    /// Builds a colour cube that zeroes alpha near the key colour. Using a cube
    /// keeps this a single GPU pass and works for any key colour.
    private func applyChroma(_ image: CIImage, spec: AuraVideoSpec) -> CIImage? {
        guard num(spec.chroma["enabled"]) > 0.5 else { return nil }
        let rgb = (spec.chroma["color"] as? [Double]) ?? [0, 1, 0]
        let key = SIMD3<Double>(
            rgb.count > 0 ? rgb[0] : 0,
            rgb.count > 1 ? rgb[1] : 1,
            rgb.count > 2 ? rgb[2] : 0
        )
        let similarity = max(0.01, num(spec.chroma["similarity"], fallback: 0.32))
        let smooth = max(0.001, num(spec.chroma["smooth"], fallback: 0.12))

        let cacheKey = "\(key.x)-\(key.y)-\(key.z)-\(similarity)-\(smooth)"
        let data: Data
        cubeLock.lock()
        if let cached = cubeCache[cacheKey] {
            data = cached
            cubeLock.unlock()
        } else {
            cubeLock.unlock()
            data = buildCube(key: key, similarity: similarity, smooth: smooth)
            cubeLock.lock()
            cubeCache[cacheKey] = data
            cubeLock.unlock()
        }

        return image.applyingFilter("CIColorCube", parameters: [
            "inputCubeDimension": 32,
            "inputCubeData": data,
        ])
    }

    private func buildCube(key: SIMD3<Double>, similarity: Double, smooth: Double) -> Data {
        let dim = 32
        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)
        var offset = 0
        for b in 0..<dim {
            let bv = Double(b) / Double(dim - 1)
            for g in 0..<dim {
                let gv = Double(g) / Double(dim - 1)
                for r in 0..<dim {
                    let rv = Double(r) / Double(dim - 1)
                    let dist = sqrt(pow(rv - key.x, 2) + pow(gv - key.y, 2) + pow(bv - key.z, 2))
                    let alpha: Double
                    if dist <= similarity {
                        alpha = 0
                    } else if dist >= similarity + smooth {
                        alpha = 1
                    } else {
                        alpha = (dist - similarity) / smooth
                    }
                    // Colour cubes operate on premultiplied RGBA.
                    cube[offset + 0] = Float(rv * alpha)
                    cube[offset + 1] = Float(gv * alpha)
                    cube[offset + 2] = Float(bv * alpha)
                    cube[offset + 3] = Float(alpha)
                    offset += 4
                }
            }
        }
        return cube.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    // MARK: Keyframes

    private struct KeyState {
        var x = 0.0
        var y = 0.0
        var scale = 1.0
        var rot = 0.0
        var opacity = 1.0
    }

    private func keyState(transform: [String: Any], keyframes: [[String: Any]], at local: Double) -> KeyState {
        var base = KeyState(
            x: num(transform["x"]),
            y: num(transform["y"]),
            scale: num(transform["scale"], fallback: 1),
            rot: num(transform["rot"]),
            opacity: num(transform["opacity"], fallback: 1)
        )
        guard !keyframes.isEmpty else { return base }

        let frames = keyframes.sorted { num($0["t"]) < num($1["t"]) }
        if frames.count == 1 { return merge(frames[0], into: base) }
        if local <= num(frames[0]["t"]) { return merge(frames[0], into: base) }
        if let last = frames.last, local >= num(last["t"]) { return merge(last, into: base) }

        for i in 0..<(frames.count - 1) {
            let a = frames[i], b = frames[i + 1]
            let at = num(a["t"]), bt = num(b["t"])
            guard local >= at, local <= bt else { continue }
            let raw = bt - at > 0.0001 ? (local - at) / (bt - at) : 1
            let eased = ease(raw, name: (b["ease"] as? String) ?? "smooth")
            let sa = merge(a, into: base)
            let sb = merge(b, into: base)
            return KeyState(
                x: sa.x + (sb.x - sa.x) * eased,
                y: sa.y + (sb.y - sa.y) * eased,
                scale: sa.scale + (sb.scale - sa.scale) * eased,
                rot: sa.rot + (sb.rot - sa.rot) * eased,
                opacity: sa.opacity + (sb.opacity - sa.opacity) * eased
            )
        }
        return base
    }

    private func merge(_ frame: [String: Any], into base: KeyState) -> KeyState {
        KeyState(
            x: num(frame["x"], fallback: base.x),
            y: num(frame["y"], fallback: base.y),
            scale: num(frame["scale"], fallback: base.scale),
            rot: num(frame["rot"], fallback: base.rot),
            opacity: num(frame["opacity"], fallback: base.opacity)
        )
    }

    /// Clip in / out animations (fade, pop, slide, bounce, spin).
    private func animationAlpha(spec: AuraTextSpec, local: Double, duration: Double) -> (opacity: Double, scale: Double) {
        var opacity = 1.0
        var scale = 1.0
        let inType = (spec.animIn["type"] as? String) ?? "none"
        let inDur = max(0.01, num(spec.animIn["duration"], fallback: 0.4))
        let outType = (spec.animOut["type"] as? String) ?? "none"
        let outDur = max(0.01, num(spec.animOut["duration"], fallback: 0.4))

        if inType != "none", local < inDur {
            let p = ease(local / inDur, name: "expo")
            switch inType {
            case "fade": opacity *= p
            case "pop": opacity *= min(1, p * 1.4); scale *= 0.62 + 0.38 * p
            case "slide": opacity *= p
            case "bounce": opacity *= min(1, p * 2)
            case "spin": opacity *= p; scale *= 0.55 + 0.45 * p
            default: break
            }
        }
        if outType != "none", local > duration - outDur {
            let p = ease(max(0, duration - local) / outDur, name: "expo")
            switch outType {
            case "fade": opacity *= p
            case "pop": opacity *= p; scale *= 0.6 + 0.4 * p
            case "slide": opacity *= p
            case "bounce": opacity *= 0.3 + 0.7 * p
            case "spin": opacity *= p; scale *= 0.55 + 0.45 * p
            default: break
            }
        }
        return (opacity, scale)
    }

    private func ease(_ t: Double, name: String) -> Double {
        let x = max(0, min(1, t))
        switch name {
        case "linear":    return x
        case "easeIn":    return x * x
        case "easeOut":   return 1 - (1 - x) * (1 - x)
        case "easeInOut": return x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2
        case "spring", "back":
            let c = 1.70158
            return 1 + (c + 1) * pow(x - 1, 3) + c * pow(x - 1, 2)
        case "expo", "snap": return x >= 1 ? 1 : 1 - pow(2, -10 * x)
        default: return x * x * (3 - 2 * x)
        }
    }

    private func num(_ any: Any?, fallback: Double = 0) -> Double {
        if let d = any as? Double { return d }
        if let n = any as? NSNumber { return n.doubleValue }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String, let d = Double(s) { return d }
        return fallback
    }
}

// MARK: - Helpers

private func timeMin(_ a: CMTime, _ b: CMTime) -> CMTime {
    guard b.isNumeric, b.seconds > 0 else { return a }
    return a.seconds <= b.seconds ? a : b
}

private extension CIImage {
    /// Multiplies the alpha channel while keeping colour, then premultiplies so
    /// `composited(over:)` blends correctly.
    func applyingOpacity(_ alpha: Double) -> CIImage {
        let a = max(0, min(1, alpha))
        return applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 1, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 1, w: 0),
            "inputAVector": CIVector(x: 0, y: 0, z: 0, w: a),
        ]).applyingFilter("CIPremultiply")
    }
}
