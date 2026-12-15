import Foundation
import AVFoundation
import Photos
import UIKit
import Combine

public enum ExportResolution: String, CaseIterable, Identifiable, Sendable {
    case p720 = "720p"
    case p1080 = "1080p"
    case k2 = "2K"
    case k4 = "4K"

    public var id: String { rawValue }

    public var baseHeight: Int {
        switch self {
        case .p720: return 720
        case .p1080: return 1080
        case .k2: return 1440
        case .k4: return 2160
        }
    }
}

public enum ExportFrameRate: Int, CaseIterable, Identifiable, Sendable {
    case fps24 = 24
    case fps30 = 30
    case fps60 = 60

    public var id: Int { rawValue }
    public var label: String { "\(rawValue) fps" }
}

public enum ExportBitrateQuality: String, CaseIterable, Identifiable, Sendable {
    case low = "Low"
    case recommended = "Recommended"
    case high = "High"

    public var id: String { rawValue }

    /// Bitrate in bits per second scaled by resolution, capped at 50 Mbps.
    public func bitsPerSecond(for resolution: ExportResolution) -> Int {
        let baseMbps: Double
        switch (resolution, self) {
        case (.p720, .low): baseMbps = 4
        case (.p720, .recommended): baseMbps = 8
        case (.p720, .high): baseMbps = 14
        case (.p1080, .low): baseMbps = 8
        case (.p1080, .recommended): baseMbps = 16
        case (.p1080, .high): baseMbps = 28
        case (.k2, .low): baseMbps = 14
        case (.k2, .recommended): baseMbps = 24
        case (.k2, .high): baseMbps = 38
        case (.k4, .low): baseMbps = 20
        case (.k4, .recommended): baseMbps = 35
        case (.k4, .high): baseMbps = 50
        }
        return Int(min(50.0, baseMbps) * 1_000_000)
    }
}

public struct ExportSettings: Equatable, Sendable {
    public var resolution: ExportResolution
    public var frameRate: ExportFrameRate
    public var bitrate: ExportBitrateQuality
    public var useHEVC: Bool

    public init(
        resolution: ExportResolution = .p1080,
        frameRate: ExportFrameRate = .fps30,
        bitrate: ExportBitrateQuality = .recommended,
        useHEVC: Bool = false
    ) {
        self.resolution = resolution
        self.frameRate = frameRate
        self.bitrate = bitrate
        self.useHEVC = useHEVC
    }

    public func estimatedFileSizeBytes(durationSeconds: Double) -> Int64 {
        let videoBps = Double(bitrate.bitsPerSecond(for: resolution))
        let audioBps = 192_000.0
        let totalBytes = ((videoBps + audioBps) / 8.0) * max(1.0, durationSeconds)
        return Int64(totalBytes)
    }
}

public enum ExportState: Equatable {
    case idle
    case exporting(progress: Double)
    case completed(URL)
    case failed(String)
}

/// Hardware-accelerated export engine with custom resolution/FPS/bitrate (up to 50 Mbps),
/// background task continuation, real-time progress, and direct Photos Library saving.
@MainActor
public final class ExportManager: ObservableObject {
    public static let shared = ExportManager()

    @Published public private(set) var state: ExportState = .idle
    private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
    private var exportTask: Task<Void, Never>?

    private init() {}

    public func reset() {
        exportTask?.cancel()
        exportTask = nil
        state = .idle
    }

    public func cancelExport() {
        exportTask?.cancel()
        exportTask = nil
        endBackgroundTask()
        state = .idle
    }

    public func startExport(project: Project, settings: ExportSettings) {
        exportTask?.cancel()
        state = .exporting(progress: 0.0)
        beginBackgroundTask()

        exportTask = Task { [weak self] in
            guard let self else { return }
            do {
                let outputURL = try await self.performExport(project: project, settings: settings)
                self.state = .completed(outputURL)
                HapticManager.shared.notifySuccess()
            } catch is CancellationError {
                self.state = .idle
            } catch {
                self.state = .failed(error.localizedDescription)
                HapticManager.shared.notifyError()
            }
            self.endBackgroundTask()
        }
    }

    private func performExport(project: Project, settings: ExportSettings) async throws -> URL {
        let built = try await CompositionEngine.shared.buildComposition(
            for: project,
            baseHeight: settings.resolution.baseHeight,
            frameRate: settings.frameRate.rawValue
        )

        let outputURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("Auracut_\(Int(Date().timeIntervalSince1970)).mp4")
        try? FileManager.default.removeItem(at: outputURL)

        let renderSize = built.videoComposition.renderSize
        let bitrateBps = settings.bitrate.bitsPerSecond(for: settings.resolution)

        let reader = try AVAssetReader(asset: built.composition)
        let writer = try AVAssetWriter(outputURL: outputURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true

        // Video pipeline
        let videoTracks = try await built.composition.loadTracks(withMediaType: .video)
        guard !videoTracks.isEmpty else {
            throw NSError(domain: "ExportManager", code: 400, userInfo: [NSLocalizedDescriptionKey: "Add at least one video clip before exporting."])
        }

        let videoReaderOutput = AVAssetReaderVideoCompositionOutput(
            videoTracks: videoTracks,
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        )
        videoReaderOutput.videoComposition = built.videoComposition
        videoReaderOutput.alwaysCopiesSampleData = false
        reader.add(videoReaderOutput)

        let codec: AVVideoCodecType = settings.useHEVC ? .hevc : .h264
        let videoWriterInput = AVAssetWriterInput(
            mediaType: .video,
            outputSettings: [
                AVVideoCodecKey: codec,
                AVVideoWidthKey: Int(renderSize.width),
                AVVideoHeightKey: Int(renderSize.height),
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitrateBps,
                    AVVideoExpectedSourceFrameRateKey: settings.frameRate.rawValue
                ]
            ]
        )
        videoWriterInput.expectsMediaDataInRealTime = false
        writer.add(videoWriterInput)

        // Audio pipeline (optional if project has audio)
        let audioTracks = try await built.composition.loadTracks(withMediaType: .audio)
        var audioReaderOutput: AVAssetReaderAudioMixOutput?
        var audioWriterInput: AVAssetWriterInput?

        if !audioTracks.isEmpty {
            let aRead = AVAssetReaderAudioMixOutput(
                audioTracks: audioTracks,
                audioSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey: 16,
                    AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false,
                    AVLinearPCMIsNonInterleaved: false
                ]
            )
            aRead.audioMix = built.audioMix
            if reader.canAdd(aRead) {
                reader.add(aRead)
                audioReaderOutput = aRead
            }

            let aWrite = AVAssetWriterInput(
                mediaType: .audio,
                outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC,
                    AVNumberOfChannelsKey: 2,
                    AVSampleRateKey: 44100,
                    AVEncoderBitRateKey: 192_000
                ]
            )
            aWrite.expectsMediaDataInRealTime = false
            if writer.canAdd(aWrite) {
                writer.add(aWrite)
                audioWriterInput = aWrite
            }
        }

        guard reader.startReading(), writer.startWriting() else {
            throw reader.error ?? writer.error ?? NSError(domain: "ExportManager", code: 500, userInfo: [NSLocalizedDescriptionKey: "Failed to start export pipeline."])
        }
        writer.startSession(atSourceTime: .zero)

        let totalDuration = max(0.1, built.duration)

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let videoQueue = DispatchQueue(label: "com.auracut.export.video")
            let audioQueue = DispatchQueue(label: "com.auracut.export.audio")
            let group = DispatchGroup()

            group.enter()
            videoWriterInput.requestMediaDataWhenReady(on: videoQueue) {
                while videoWriterInput.isReadyForMoreMediaData {
                    if Task.isCancelled {
                        reader.cancelReading()
                        videoWriterInput.markAsFinished()
                        group.leave()
                        return
                    }
                    if let sampleBuffer = videoReaderOutput.copyNextSampleBuffer() {
                        let pts = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
                        let pct = min(0.99, max(0.0, pts / totalDuration))
                        Task { @MainActor [weak self] in
                            self?.state = .exporting(progress: pct)
                        }
                        if !videoWriterInput.append(sampleBuffer) {
                            videoWriterInput.markAsFinished()
                            group.leave()
                            return
                        }
                    } else {
                        videoWriterInput.markAsFinished()
                        group.leave()
                        return
                    }
                }
            }

            if let aRead = audioReaderOutput, let aWrite = audioWriterInput {
                group.enter()
                aWrite.requestMediaDataWhenReady(on: audioQueue) {
                    while aWrite.isReadyForMoreMediaData {
                        if let sampleBuffer = aRead.copyNextSampleBuffer() {
                            if !aWrite.append(sampleBuffer) {
                                aWrite.markAsFinished()
                                group.leave()
                                return
                            }
                        } else {
                            aWrite.markAsFinished()
                            group.leave()
                            return
                        }
                    }
                }
            }

            group.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                if Task.isCancelled {
                    writer.cancelWriting()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                writer.finishWriting {
                    if let error = writer.error ?? reader.error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume(returning: ())
                    }
                }
            }
        }

        return outputURL
    }

    // MARK: - Save to Photos Library

    public func saveToPhotosLibrary(fileURL: URL) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw NSError(
                domain: "ExportManager",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Photo Library permission denied. Enable access in Settings."]
            )
        }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
        }
        HapticManager.shared.notifySuccess()
    }

    private func beginBackgroundTask() {
        endBackgroundTask()
        backgroundTaskID = UIApplication.shared.beginBackgroundTask(withName: "AuracutVideoExport") { [weak self] in
            self?.endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        if backgroundTaskID != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskID)
            backgroundTaskID = .invalid
        }
    }
}
