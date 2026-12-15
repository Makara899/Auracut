import Foundation
import Speech
import AVFoundation

public struct CaptionSegment: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let text: String
    public let startTime: Double
    public let duration: Double

    public init(id: UUID = UUID(), text: String, startTime: Double, duration: Double) {
        self.id = id
        self.text = text
        self.startTime = startTime
        self.duration = duration
    }
}

/// One-tap automated subtitle generation powered by Apple `SFSpeechRecognizer`.
/// Extracts audio from the target clip, transcribes with word-level timestamps,
/// and groups dialogue into readable, synced subtitle `Clip` blocks.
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
                userInfo: [NSLocalizedDescriptionKey: "Speech recognizer is currently unavailable."]
            )
        }

        let request = SFSpeechURLRecognitionRequest(url: mediaURL)
        request.shouldReportPartialResults = false
        request.addsPunctuation = true

        let transcription: SFTranscription = try await withCheckedThrowingContinuation { continuation in
            var didResume = false
            recognizer.recognitionTask(with: request) { result, error in
                if let error, !didResume {
                    didResume = true
                    continuation.resume(throwing: error)
                    return
                }
                if let result, result.isFinal, !didResume {
                    didResume = true
                    continuation.resume(returning: result.bestTranscription)
                }
            }
        }

        let segments = groupWordsIntoCaptionBlocks(transcription.segments)
        return segments.map { segment in
            var style = TextOverlayStyle(
                text: segment.text,
                fontName: "AvenirNext-Bold",
                fontSize: 32,
                textColor: .white,
                strokeColor: .black,
                strokeWidth: 2.0,
                shadowEnabled: true,
                shadowRadius: 4.0,
                backgroundPillEnabled: true,
                backgroundPillColor: CodableColor(red: 0, green: 0, blue: 0, alpha: 0.72),
                animation: .fade,
                animationDuration: 0.18
            )
            style.curvature = 0.0

            return Clip(
                type: .text,
                displayName: segment.text,
                sourceDuration: segment.duration,
                sourceStartTime: 0,
                sourceTrimDuration: segment.duration,
                timelineStartTime: clipTimelineStart + segment.startTime,
                transform: ClipTransform(positionX: 0.0, positionY: 0.72, scale: 1.0, rotation: 0.0, opacity: 1.0),
                textStyle: style
            )
        }
    }

    private func groupWordsIntoCaptionBlocks(_ words: [SFTranscriptionSegment]) -> [CaptionSegment] {
        guard !words.isEmpty else { return [] }
        var blocks: [CaptionSegment] = []

        var currentWords: [String] = []
        var blockStart: Double = words[0].timestamp
        var blockEnd: Double = words[0].timestamp + max(0.3, words[0].duration)

        for word in words {
            let wordEnd = word.timestamp + max(0.25, word.duration)
            let gap = word.timestamp - blockEnd
            let projectedDuration = wordEnd - blockStart

            if !currentWords.isEmpty && (currentWords.count >= 5 || projectedDuration > 2.4 || gap > 0.6) {
                blocks.append(
                    CaptionSegment(
                        text: currentWords.joined(separator: " "),
                        startTime: blockStart,
                        duration: max(0.35, blockEnd - blockStart)
                    )
                )
                currentWords = [word.substring]
                blockStart = word.timestamp
                blockEnd = wordEnd
            } else {
                currentWords.append(word.substring)
                blockEnd = max(blockEnd, wordEnd)
            }
        }

        if !currentWords.isEmpty {
            blocks.append(
                CaptionSegment(
                    text: currentWords.joined(separator: " "),
                    startTime: blockStart,
                    duration: max(0.35, blockEnd - blockStart)
                )
            )
        }

        return blocks
    }
}
