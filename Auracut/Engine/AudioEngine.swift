import Foundation
import AVFoundation
import Combine

/// Handles live voiceover recording with real-time dB metering, audio extraction from video,
/// voice effect processing (`AVAudioUnitTimePitch` / `AVAudioUnitEQ` / `AVAudioUnitDelay`),
/// and procedural built-in sound effects.
@MainActor
public final class AudioEngine: NSObject, ObservableObject {
    public static let shared = AudioEngine()

    @Published public private(set) var isRecording: Bool = false
    @Published public private(set) var currentDecibels: Float = -60.0
    @Published public private(set) var liveMeterHistory: [Float] = []
    @Published public private(set) var recordingDuration: Double = 0.0

    private var audioRecorder: AVAudioRecorder?
    private var meterTimer: Timer?
    private var activeRecordingURL: URL?
    private var recordingStartDate: Date?

    private override init() {
        super.init()
    }

    // MARK: - Live Voiceover Recording

    public func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    public func startVoiceoverRecording(projectId: UUID) async throws -> URL {
        let granted = await requestMicrophonePermission()
        guard granted else {
            throw NSError(domain: "AudioEngine", code: 403, userInfo: [NSLocalizedDescriptionKey: "Microphone access denied."])
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
        try session.setActive(true)

        let mediaDir = ProjectPersistenceManager.shared.mediaDirectory(for: projectId)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let filename = "voiceover_\(UUID().uuidString).m4a"
        let fileURL = mediaDir.appendingPathComponent(filename)

        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]

        let recorder = try AVAudioRecorder(url: fileURL, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.prepareToRecord()
        recorder.record()

        self.audioRecorder = recorder
        self.activeRecordingURL = fileURL
        self.recordingStartDate = Date()
        self.liveMeterHistory = []
        self.recordingDuration = 0
        self.isRecording = true

        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollMeter()
            }
        }
        return fileURL
    }

    public func stopVoiceoverRecording() -> (url: URL, duration: Double)? {
        meterTimer?.invalidate()
        meterTimer = nil
        audioRecorder?.stop()
        isRecording = false

        let duration = recordingDuration
        guard let url = activeRecordingURL else { return nil }
        audioRecorder = nil
        activeRecordingURL = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return (url, max(0.1, duration))
    }

    private func pollMeter() {
        guard let recorder = audioRecorder, recorder.isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0)
        currentDecibels = power
        let normalized = max(0.05, min(1.0, (power + 55.0) / 55.0))
        liveMeterHistory.append(normalized)
        if liveMeterHistory.count > 120 {
            liveMeterHistory.removeFirst()
        }
        if let start = recordingStartDate {
            recordingDuration = Date().timeIntervalSince(start)
        }
    }

    // MARK: - Audio Extraction from Video

    public func extractAudio(from videoURL: URL, projectId: UUID) async throws -> (relativePath: String, duration: Double) {
        let asset = AVURLAsset(url: videoURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw NSError(domain: "AudioEngine", code: 404, userInfo: [NSLocalizedDescriptionKey: "Video clip has no audio track."])
        }

        let mediaDir = ProjectPersistenceManager.shared.mediaDirectory(for: projectId)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let filename = "extracted_\(UUID().uuidString).m4a"
        let outURL = mediaDir.appendingPathComponent(filename)

        guard let exportSession = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw NSError(domain: "AudioEngine", code: 500, userInfo: [NSLocalizedDescriptionKey: "Cannot initialize audio exporter."])
        }
        exportSession.outputURL = outURL
        exportSession.outputFileType = .m4a
        await exportSession.export()

        if let error = exportSession.error {
            throw error
        }
        let durationCM = try await asset.load(.duration)
        return (filename, max(0.1, CMTimeGetSeconds(durationCM)))
    }

    // MARK: - Voice Effects & Noise Reduction Offline Render (AVAudioEngine)

    public func renderProcessedAudio(
        sourceURL: URL,
        voiceEffect: VoiceEffectPreset,
        noiseReduction: Bool,
        projectId: UUID
    ) async throws -> String {
        let inputFile = try AVAudioFile(forReading: sourceURL)
        let format = inputFile.processingFormat
        let frameCount = AVAudioFrameCount(inputFile.length)

        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitchNode = AVAudioUnitTimePitch()
        pitchNode.pitch = voiceEffect.pitchCents

        let eqNode = AVAudioUnitEQ(numberOfBands: 3)
        if noiseReduction {
            // High-pass rumble filter + speech presence boost + high-shelf hiss reduction
            eqNode.bands[0].filterType = .highPass
            eqNode.bands[0].frequency = 95
            eqNode.bands[0].bypass = false

            eqNode.bands[1].filterType = .parametric
            eqNode.bands[1].frequency = 2400
            eqNode.bands[1].bandwidth = 1.2
            eqNode.bands[1].gain = 3.5
            eqNode.bands[1].bypass = false

            eqNode.bands[2].filterType = .lowPass
            eqNode.bands[2].frequency = 9500
            eqNode.bands[2].bypass = false
        }

        let delayNode = AVAudioUnitDelay()
        if voiceEffect == .echo {
            delayNode.delayTime = 0.24
            delayNode.feedback = 42
            delayNode.wetDryMix = 40
        } else if voiceEffect == .robot {
            delayNode.delayTime = 0.018
            delayNode.feedback = 65
            delayNode.wetDryMix = 55
        } else {
            delayNode.wetDryMix = 0
        }

        engine.attach(player)
        engine.attach(pitchNode)
        engine.attach(eqNode)
        engine.attach(delayNode)

        engine.connect(player, to: pitchNode, format: format)
        engine.connect(pitchNode, to: eqNode, format: format)
        engine.connect(eqNode, to: delayNode, format: format)
        engine.connect(delayNode, to: engine.mainMixerNode, format: format)

        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        player.scheduleFile(inputFile, at: nil, completionHandler: nil)
        player.play()

        let mediaDir = ProjectPersistenceManager.shared.mediaDirectory(for: projectId)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let outFilename = "fx_\(UUID().uuidString).caf"
        let outURL = mediaDir.appendingPathComponent(outFilename)
        let outputFile = try AVAudioFile(forWriting: outURL, settings: format.settings)

        guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else {
            throw NSError(domain: "AudioEngine", code: 500)
        }

        while engine.manualRenderingSampleTime < Int64(frameCount) {
            let framesToRender = min(buffer.frameCapacity, AVAudioFrameCount(Int64(frameCount) - engine.manualRenderingSampleTime))
            let status = try engine.renderOffline(framesToRender, to: buffer)
            if status == .success {
                try outputFile.write(from: buffer)
            } else {
                break
            }
        }

        player.stop()
        engine.stop()
        return outFilename
    }

    // MARK: - Built-In Synthesized Sound Effects

    public enum BuiltInSFX: String, CaseIterable, Identifiable, Sendable {
        case whoosh = "Whoosh Transition"
        case pop = "UI Pop"
        case bassDrop = "Sub Boom"
        case riser = "Cinematic Riser"

        public var id: String { rawValue }
    }

    public func generateBuiltInSFX(_ sfx: BuiltInSFX, projectId: UUID) throws -> (relativePath: String, duration: Double) {
        let sampleRate = 44100.0
        let duration: Double
        switch sfx {
        case .whoosh: duration = 0.7
        case .pop: duration = 0.25
        case .bassDrop: duration = 1.2
        case .riser: duration = 1.8
        }

        let totalFrames = AVAudioFrameCount(sampleRate * duration)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames),
              let channelData = buffer.floatChannelData?[0] else {
            throw NSError(domain: "AudioEngine", code: 500)
        }
        buffer.frameLength = totalFrames

        for i in 0..<Int(totalFrames) {
            let t = Double(i) / sampleRate
            let p = t / duration
            let sample: Double
            switch sfx {
            case .whoosh:
                let env = sin(p * .pi)
                let noise = Double.random(in: -1.0...1.0)
                let sweep = sin(2.0 * .pi * (120.0 + 700.0 * p) * t)
                sample = (noise * 0.45 + sweep * 0.35) * env * 0.7
            case .pop:
                let env = exp(-t * 22.0)
                let freq = 260.0 + 520.0 * exp(-t * 18.0)
                sample = sin(2.0 * .pi * freq * t) * env * 0.85
            case .bassDrop:
                let env = exp(-t * 2.8)
                let freq = 140.0 * exp(-t * 2.2) + 38.0
                sample = sin(2.0 * .pi * freq * t) * env * 0.9
            case .riser:
                let env = pow(p, 2.0)
                let freq = 180.0 + 1600.0 * pow(p, 2.2)
                sample = sin(2.0 * .pi * freq * t) * env * 0.65
            }
            channelData[i] = Float(sample)
        }

        let mediaDir = ProjectPersistenceManager.shared.mediaDirectory(for: projectId)
        try FileManager.default.createDirectory(at: mediaDir, withIntermediateDirectories: true)
        let filename = "sfx_\(UUID().uuidString).caf"
        let outURL = mediaDir.appendingPathComponent(filename)
        let file = try AVAudioFile(forWriting: outURL, settings: format.settings)
        try file.write(from: buffer)
        return (filename, duration)
    }
}
