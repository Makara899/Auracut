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

        let segments = groupWordsIntoCaptionBlocks(words.map { ($0.text, $0.timestamp, $0.duration) })
        let defaultFont = locale.identifier.hasPrefix("km") ? "KhmerSangamMN" : "AvenirNext-Heavy"
        return segments.map { segment in
            var style = TextOverlayStyle(
                text: segment.text,
                fontName: defaultFont,
                fontSize: 34,
                textColor: .white,
                highlightColor: .yellow,
                strokeColor: .black,
                strokeWidth: 2.5,
                shadowEnabled: true,
                shadowRadius: 5.0,
                backgroundPillEnabled: true,
                backgroundPillColor: CodableColor(red: 0, green: 0, blue: 0, alpha: 0.72),
                animation: .karaoke,
                animationDuration: 0.18,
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
                transform: ClipTransform(positionX: 0.0, positionY: 0.68, scale: 1.0, rotation: 0.0, opacity: 1.0),
                textStyle: style
            )
        }
    }

    private func groupWordsIntoCaptionBlocks(_ words: [(text: String, timestamp: Double, duration: Double)]) -> [CaptionSegment] {
        guard !words.isEmpty else { return [] }
        var blocks: [CaptionSegment] = []

        var currentWords: [(text: String, start: Double, end: Double)] = []
        var blockStart: Double = words[0].timestamp
        var blockEnd: Double = words[0].timestamp + max(0.3, words[0].duration)

        func flushBlock() {
            guard !currentWords.isEmpty else { return }
            let mapped = currentWords.map {
                CaptionWord(
                    text: $0.text,
                    startOffset: max(0.0, $0.start - blockStart),
                    endOffset: max(0.05, $0.end - blockStart)
                )
            }
            blocks.append(
                CaptionSegment(
                    text: currentWords.map(\.text).joined(separator: " "),
                    startTime: blockStart,
                    duration: max(0.35, blockEnd - blockStart),
                    words: mapped
                )
            )
        }

        for word in words {
            let wordEnd = word.timestamp + max(0.25, word.duration)
            let gap = word.timestamp - blockEnd
            let projectedDuration = wordEnd - blockStart

            if !currentWords.isEmpty && (currentWords.count >= 5 || projectedDuration > 2.4 || gap > 0.6) {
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
