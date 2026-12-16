import Foundation
import Speech
import AVFoundation

public struct CaptionSegment: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let text: String
    public let startTime: Double
    public let duration: Double
    public let words: [CaptionWord]

    public init(id: UUID = UUID(), text: String, startTime: Double, duration: Double, words: [CaptionWord] = []) {
        self.id = id
        self.text = text
        self.startTime = startTime
        self.duration = duration
        self.words = words
    }
}

/// Accurate one-tap automated subtitle generation powered by Apple `SFSpeechRecognizer`.
/// Extracts the EXACT trimmed audio segment into a clean `.m4a` before transcription,
/// maps word timestamps accurately with clip speed, and styles crisp CapCut Karaoke subtitles.
public actor AutoCaptionService {
    public static let shared = AutoCaptionService()

    public func requestAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    public func generateCaptions(
        for mediaURL: URL,
        sourceStartTime: Double = 0.0,
        sourceTrimDuration: Double? = nil,
        clipSpeed: Double = 1.0,
        clipTimelineStart: Double,
        locale: Locale = Locale(identifier: "en-US")
    ) async throws -> [Clip] {
        let status = await requestAuthorization()
        guard status == .authorized else {
            throw NSError(
                domain: "AutoCaptionService",
                code: 403,
                userInfo: [NSLocalizedDescriptionKey: "Speech recognition permission is required to generate auto-captions."]
            )
        }

        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            throw NSError(
                domain: "AutoCaptionService",
                code: 503,
                userInfo: [NSLocalizedDescriptionKey: "Speech recognizer is currently unavailable for \(locale.identifier)."]
            )
        }

        // 1. Export the EXACT trimmed audio slice into a clean .m4a so timestamps match the timeline 1:1!
        let cleanAudioURL = try await exportTrimmedAudioForTranscription(
            sourceURL: mediaURL,
            startTime: sourceStartTime,
            trimDuration: sourceTrimDuration
        )
        defer { try? FileManager.default.removeItem(at: cleanAudioURL) }

        let request = SFSpeechURLRecognitionRequest(url: cleanAudioURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        request.taskHint = .dictation

        struct WordToken: Sendable {
            let text: String
            let timestamp: Double
            let duration: Double
        }

        let words: [WordToken] = try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            recognizer.recognitionTask(with: request) { result, error in
                if let error, !didResume {
                    didResume = true
                    continuation.resume(throwing: error)
                    return
                }
                if let result, result.isFinal, !didResume {
                    didResume = true
                    let mapped = result.bestTranscription.segments.map {
                        WordToken(text: $0.substring, timestamp: $0.timestamp, duration: $0.duration)
                    }
                    continuation.resume(returning: mapped)
                }
            }
        }

        let speed = max(0.1, clipSpeed)
        let scaledWords = words.map {
            (text: $0.text, timestamp: $0.timestamp / speed, duration: max(0.12, $0.duration / speed))
        }

        let segments = groupWordsIntoCaptionBlocks(scaledWords)
        let defaultFont = locale.identifier.hasPrefix("km") ? "KhmerSangamMN" : "AvenirNext-Heavy"
        return segments.map { segment in
            var style = TextOverlayStyle(
                text: segment.text,
                fontName: defaultFont,
                fontSize: 38,
                textColor: .white,
                highlightColor: .yellow,
                strokeColor: .black,
                strokeWidth: 3.5,
                shadowEnabled: true,
                shadowRadius: 6.0,
                backgroundPillEnabled: true,
                backgroundPillColor: CodableColor(red: 0, green: 0, blue: 0, alpha: 0.80),
                animation: .karaoke,
                animationDuration: 0.12,
                captionWords: segment.words
            )
            style.curvature = 0.0

            return Clip(
                type: .text,
                displayName: segment.text,
                sourceDuration: segment.duration,
                sourceStartTime: 0,
                sourceTrimDuration: segment.duration,
                timelineStartTime: clipTimelineStart + segment.startTime,
                transform: ClipTransform(positionX: 0.0, positionY: 0.66, scale: 1.0, rotation: 0.0, opacity: 1.0),
                textStyle: style
            )
        }
    }

    /// Exports only the active trimmed audio range to a clean `.m4a` file for accurate Speech Recognition.
    private func exportTrimmedAudioForTranscription(
        sourceURL: URL,
        startTime: Double,
        trimDuration: Double?
    ) async throws -> URL {
        let asset = AVURLAsset(url: sourceURL)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard !audioTracks.isEmpty else {
            throw NSError(domain: "AutoCaptionService", code: 404, userInfo: [NSLocalizedDescriptionKey: "Selected clip has no audio track."])
        }

        let totalDur = CMTimeGetSeconds(try await asset.load(.duration))
        let safeStart = max(0.0, min(startTime, max(0.0, totalDur - 0.1)))
        let safeDur = min(trimDuration ?? totalDur, max(0.1, totalDur - safeStart))

        let outURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("auracut_caption_\(UUID().uuidString).m4a")
        try? FileManager.default.removeItem(at: outURL)

        guard let exporter = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            return sourceURL
        }
        exporter.outputURL = outURL
        exporter.outputFileType = .m4a
        exporter.timeRange = CMTimeRange(
            start: CMTime(seconds: safeStart, preferredTimescale: 600),
            duration: CMTime(seconds: safeDur, preferredTimescale: 600)
        )
        await exporter.export()

        if exporter.status == .completed, FileManager.default.fileExists(atPath: outURL.path) {
            return outURL
        }
        return sourceURL
    }

    private func groupWordsIntoCaptionBlocks(_ words: [(text: String, timestamp: Double, duration: Double)]) -> [CaptionSegment] {
        guard !words.isEmpty else { return [] }
        var blocks: [CaptionSegment] = []

        var currentWords: [(text: String, start: Double, end: Double)] = []
        var blockStart: Double = words[0].timestamp
        var blockEnd: Double = words[0].timestamp + max(0.22, words[0].duration)

        func flushBlock() {
            guard !currentWords.isEmpty else { return }
            let mapped = currentWords.map {
                CaptionWord(
                    text: $0.text,
                    startOffset: max(0.0, $0.start - blockStart),
                    endOffset: max(0.08, $0.end - blockStart)
                )
            }
            blocks.append(
                CaptionSegment(
                    text: currentWords.map(\.text).joined(separator: " "),
                    startTime: blockStart,
                    duration: max(0.3, blockEnd - blockStart),
                    words: mapped
                )
            )
        }

        for word in words {
            let wordEnd = word.timestamp + max(0.18, word.duration)
            let gap = word.timestamp - blockEnd
            let projectedDuration = wordEnd - blockStart

            // Short, punchy 3-4 word CapCut caption lines for crisp readability & tight sound sync
            if !currentWords.isEmpty && (currentWords.count >= 4 || projectedDuration > 1.8 || gap > 0.45) {
                flushBlock()
                currentWords = [(word.text, word.timestamp, wordEnd)]
                blockStart = word.timestamp
                blockEnd = wordEnd
            } else {
                currentWords.append((word.text, word.timestamp, wordEnd))
                blockEnd = max(blockEnd, wordEnd)
            }
        }

        flushBlock()
        return blocks
    }
}
