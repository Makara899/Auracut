import Foundation
import Vision
import CoreImage
import CoreGraphics

public struct FaceTrackingObservation: Sendable, Equatable {
    /// Normalized bounding box (0...1, origin bottom-left in Vision coordinates).
    public let boundingBox: CGRect
    /// Normalized center converted to Auracut canvas space (-1...1).
    public let normalizedCenterX: Double
    public let normalizedCenterY: Double
}

/// Apple Vision AI service providing:
/// - Person Segmentation (`VNGeneratePersonSegmentationRequest`) for zero-green-screen cutout
/// - Face Landmark Detection (`VNDetectFaceLandmarksRequest`) for face-tracked stickers
/// - Text Recognition (`VNRecognizeTextRequest`) for on-screen OCR extraction
public final class VisionCutoutService: @unchecked Sendable {
    public static let shared = VisionCutoutService()

    private let sequenceHandler = VNSequenceRequestHandler()
    private let lock = NSLock()

    private init() {}

    /// Synchronous person segmentation invoked on the compositor's render queue.
    public func segmentPersonSync(from image: CIImage) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }

        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .balanced
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8

        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let maskPixelBuffer = request.results?.first?.pixelBuffer else {
                return nil
            }
            return CIImage(cvPixelBuffer: maskPixelBuffer)
        } catch {
            return nil
        }
    }

    /// Synchronous primary face center detector (returns normalized Auracut coordinates -1...1)
    /// for real-time face-tracked stickers inside the compositor.
    public func detectPrimaryFaceSync(in image: CIImage) -> CGPoint? {
        lock.lock()
        defer { lock.unlock() }

        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(ciImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let face = request.results?.first else { return nil }
            let box = face.boundingBox
            let cx = (box.midX - 0.5) * 2.0
            let cy = ((1.0 - box.midY) - 0.5) * 2.0
            return CGPoint(x: cx, y: cy)
        } catch {
            return nil
        }
    }

    /// Detects face landmarks in a `CIImage` to drive face-tracked stickers or overlays.
    public func detectFaces(in image: CIImage) async -> [FaceTrackingObservation] {
        await Task.detached(priority: .userInitiated) {
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(ciImage: image, options: [:])
            do {
                try handler.perform([request])
                let faces = request.results ?? []
                return faces.map { face in
                    let box = face.boundingBox
                    let cx = (box.midX - 0.5) * 2.0
                    let cy = ((1.0 - box.midY) - 0.5) * 2.0
                    return FaceTrackingObservation(
                        boundingBox: box,
                        normalizedCenterX: cx,
                        normalizedCenterY: cy
                    )
                }
            } catch {
                return []
            }
        }.value
    }

    /// Recognizes on-screen text from a video frame via `VNRecognizeTextRequest`.
    public func recognizeText(in image: CIImage) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true

            let handler = VNImageRequestHandler(ciImage: image, options: [:])
            do {
                try handler.perform([request])
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            } catch {
                return []
            }
        }.value
    }
}
