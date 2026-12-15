import Foundation
import AVFoundation
import Accelerate
import UIKit

public struct WaveformData: Sendable, Equatable {
    /// Normalized peak amplitudes [0.0 ... 1.0].
    public let samples: [Float]
    /// Detected beat timestamps (seconds from start of audio).
    public let beatTimestamps: [Double]
    public let duration: Double

    public static let empty = WaveformData(samples: [], beatTimestamps: [], duration: 0)
}

/// Asynchronous audio waveform & transient beat detector with LRU caching.
public actor WaveformGenerator {
    public static let shared = WaveformGenerator()

    private var cache: [String: WaveformData] = [:]
    private var insertionOrder: [String] = []
    private let maxCachedItems = 40

    public init() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            Task { await self.purgeCache() }
        }
    }

    public func purgeCache() {
        cache.removeAll()
        insertionOrder.removeAll()
    }

    /// Generates normalized RMS/peak waveform bins and detects beat markers via transient energy flux.
    public func waveform(for url: URL, targetSampleCount: Int = 180) async -> WaveformData {
        let key = "\(url.path)#\(targetSampleCount)"
        if let cached = cache[key] {
            return cached
        }

        let computed = await Self.extractWaveform(url: url, targetSampleCount: max(16, targetSampleCount))
        store(key: key, value: computed)
        return computed
    }

    private func store(key: String, value: WaveformData) {
        if cache[key] == nil {
            insertionOrder.append(key)
        }
        cache[key] = value
        while insertionOrder.count > maxCachedItems {
            let oldest = insertionOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
    }

    private static func extractWaveform(url: URL, targetSampleCount: Int) async -> WaveformData {
        guard FileManager.default.fileExists(atPath: url.path) else { return .empty }
        let asset = AVURLAsset(url: url)

        guard let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first,
              let durationCM = try? await asset.load(.duration) else {
            return .empty
        }
        let durationSeconds = CMTimeGetSeconds(durationCM)
        guard durationSeconds.isFinite, durationSeconds > 0 else { return .empty }

        do {
            let reader = try AVAssetReader(asset: asset)
            let outputSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
                AVNumberOfChannelsKey: 1,
                AVSampleRateKey: 22050
            ]
            let output = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: outputSettings)
            output.alwaysCopiesSampleData = false
            guard reader.canAdd(output) else { return .empty }
            reader.add(output)
            guard reader.startReading() else { return .empty }

            var allSamples: [Float] = []
            allSamples.reserveCapacity(Int(durationSeconds * 22050))

            while reader.status == .reading, let sampleBuffer = output.copyNextSampleBuffer() {
                guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
                var length = 0
                var dataPointer: UnsafeMutablePointer<Int8>?
                let status = CMBlockBufferGetDataPointer(
                    blockBuffer,
                    atOffset: 0,
                    lengthAtOffsetOut: nil,
                    totalLengthOut: &length,
                    dataPointerOut: &dataPointer
                )
                guard status == kCMBlockBufferNoErr, let ptr = dataPointer, length > 0 else { continue }
                let floatCount = length / MemoryLayout<Float>.size
                ptr.withMemoryRebound(to: Float.self, capacity: floatCount) { floatPtr in
                    let buffer = UnsafeBufferPointer(start: floatPtr, count: floatCount)
                    allSamples.append(contentsOf: buffer)
                }
            }

            guard !allSamples.isEmpty else { return .empty }

            // Downsample into visual waveform peaks using vDSP
            let samplesPerBin = max(1, allSamples.count / targetSampleCount)
            var bins: [Float] = []
            bins.reserveCapacity(targetSampleCount)
            var maxPeak: Float = 0.0001

            var offset = 0
            while offset < allSamples.count && bins.count < targetSampleCount {
                let count = min(samplesPerBin, allSamples.count - offset)
                var rms: Float = 0
                allSamples.withUnsafeBufferPointer { buf in
                    vDSP_rmsqv(buf.baseAddress! + offset, 1, &rms, vDSP_Length(count))
                }
                maxPeak = max(maxPeak, rms)
                bins.append(rms)
                offset += samplesPerBin
            }

            let normalized = bins.map { min(1.0, $0 / maxPeak) }

            // Detect transient beats using short-window energy flux
            let beats = detectBeats(samples: allSamples, sampleRate: 22050.0, duration: durationSeconds)
            return WaveformData(samples: normalized, beatTimestamps: beats, duration: durationSeconds)
        } catch {
            return .empty
        }
    }

    /// Transient amplitude / energy flux detector for automatic yellow beat markers.
    private static func detectBeats(samples: [Float], sampleRate: Double, duration: Double) -> [Double] {
        let hopSize = 1024
        guard samples.count > hopSize * 4 else { return [] }

        var energies: [Float] = []
        energies.reserveCapacity(samples.count / hopSize)
        var i = 0
        while i + hopSize <= samples.count {
            var rms: Float = 0
            samples.withUnsafeBufferPointer { buf in
                vDSP_rmsqv(buf.baseAddress! + i, 1, &rms, vDSP_Length(hopSize))
            }
            energies.append(rms)
            i += hopSize
        }

        let windowSize = 16
        var beats: [Double] = []
        let minBeatInterval = 0.28 // ~214 BPM max density
        var lastBeatTime = -minBeatInterval

        for idx in 1..<energies.count {
            let start = max(0, idx - windowSize)
            let end = min(energies.count, idx + windowSize)
            let localSlice = energies[start..<end]
            let localMean = localSlice.reduce(0, +) / Float(max(1, localSlice.count))

            let flux = energies[idx] - energies[idx - 1]
            let threshold = max(0.06, localMean * 1.45)

            if energies[idx] > threshold && flux > localMean * 0.35 {
                let timestamp = (Double(idx) * Double(hopSize)) / sampleRate
                if timestamp - lastBeatTime >= minBeatInterval && timestamp < duration {
                    beats.append(timestamp)
                    lastBeatTime = timestamp
                }
            }
        }
        return beats
    }
}
