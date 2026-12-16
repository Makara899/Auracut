import Foundation
import Metal
import MetalKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import UIKit
import simd

// MARK: - Swift-side Uniform Mirrors matching Shaders.metal

struct MetalColorGradingUniforms {
    var brightness: Float
    var contrast: Float
    var saturation: Float
    var exposure: Float
    var highlights: Float
    var shadows: Float
    var temperature: Float
    var tint: Float
    var vignette: Float
    var grain: Float
    var time: Float
    var filterIntensity: Float
    var lift: SIMD3<Float>
    var splitToneWarmth: Float
    var gain: SIMD3<Float>
    var padding: Float = 0
}

struct MetalChromaKeyUniforms {
    var keyColor: SIMD3<Float>
    var intensity: Float
    var shadowTolerance: Float
    var padding: SIMD3<Float> = .zero
}

struct MetalMaskUniforms {
    var shape: Int32
    var centerX: Float
    var centerY: Float
    var radiusX: Float
    var radiusY: Float
    var rotationRad: Float
    var feather: Float
    var inverted: Int32
}

struct MetalTransitionUniforms {
    var type: Int32
    var progress: Float
    var time: Float
    var padding: Float = 0
}

struct MetalVideoFXUniforms {
    var type: Int32
    var intensity: Float
    var time: Float
    var padding: Float = 0
}

/// Zero-copy Metal + CoreImage GPU render engine powering both real-time 60/120fps preview and export.
public final class MetalRenderEngine: @unchecked Sendable {
    public static let shared = MetalRenderEngine()

    public let device: MTLDevice?
    public let commandQueue: MTLCommandQueue?
    public let ciContext: CIContext

    private var colorGradePipeline: MTLComputePipelineState?
    private var chromaKeyPipeline: MTLComputePipelineState?
    private var maskPipeline: MTLComputePipelineState?
    private var transitionPipeline: MTLComputePipelineState?
    private var videoFXPipeline: MTLComputePipelineState?
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    // Cached text/sticker rasterizations to avoid re-drawing UIKit graphics on every video frame
    private var overlayRasterCache: [String: CIImage] = [:]
    private let cacheLock = NSLock()

    private init() {
        let mtlDevice = MTLCreateSystemDefaultDevice()
        self.device = mtlDevice
        let queue = mtlDevice?.makeCommandQueue()
        self.commandQueue = queue

        if let mtlDevice, let queue {
            self.ciContext = CIContext(
                mtlCommandQueue: queue,
                options: [
                    .cacheIntermediates: false,
                    .workingColorSpace: CGColorSpaceCreateDeviceRGB(),
                    .useSoftwareRenderer: false
                ]
            )
            setupPipelines(device: mtlDevice)
        } else {
            self.ciContext = CIContext(options: [.useSoftwareRenderer: false])
        }
    }

    private func setupPipelines(device: MTLDevice) {
        guard let library = device.makeDefaultLibrary() else { return }
        if let fn = library.makeFunction(name: "auracutColorGradeKernel") {
            colorGradePipeline = try? device.makeComputePipelineState(function: fn)
        }
        if let fn = library.makeFunction(name: "auracutChromaKeyKernel") {
            chromaKeyPipeline = try? device.makeComputePipelineState(function: fn)
        }
        if let fn = library.makeFunction(name: "auracutMaskKernel") {
            maskPipeline = try? device.makeComputePipelineState(function: fn)
        }
        if let fn = library.makeFunction(name: "auracutTransitionKernel") {
            transitionPipeline = try? device.makeComputePipelineState(function: fn)
        }
        if let fn = library.makeFunction(name: "auracutVideoFXKernel") {
            videoFXPipeline = try? device.makeComputePipelineState(function: fn)
        }
    }

    // MARK: - Background Canvas Builder

    public func renderBackground(
        _ bg: CanvasBackground,
        renderSize: CGSize,
        primaryVideoImage: CIImage?
    ) -> CIImage {
        let extent = CGRect(origin: .zero, size: renderSize)

        switch bg.style {
        case .solidColor:
            let color = CIColor(
                red: bg.primaryColor.red,
                green: bg.primaryColor.green,
                blue: bg.primaryColor.blue,
                alpha: 1.0
            )
            return CIImage(color: color).cropped(to: extent)

        case .gradient:
            let filter = CIFilter.linearGradient()
            filter.point0 = CGPoint(x: 0, y: 0)
            filter.point1 = CGPoint(x: renderSize.width, y: renderSize.height)
            filter.color0 = CIColor(red: bg.primaryColor.red, green: bg.primaryColor.green, blue: bg.primaryColor.blue, alpha: 1.0)
            filter.color1 = CIColor(red: bg.secondaryColor.red, green: bg.secondaryColor.green, blue: bg.secondaryColor.blue, alpha: 1.0)
            return (filter.outputImage ?? CIImage(color: .black)).cropped(to: extent)

        case .blurredVideo:
            guard let source = primaryVideoImage else {
                return CIImage(color: .black).cropped(to: extent)
            }
            let scaleX = renderSize.width / max(1, source.extent.width)
            let scaleY = renderSize.height / max(1, source.extent.height)
            let fillScale = max(scaleX, scaleY)
            let scaled = source
                .transformed(by: CGAffineTransform(translationX: -source.extent.midX, y: -source.extent.midY))
                .transformed(by: CGAffineTransform(scaleX: fillScale, y: fillScale))
                .transformed(by: CGAffineTransform(translationX: renderSize.width * 0.5, y: renderSize.height * 0.5))
                .clampedToExtent()
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = scaled
            blur.radius = Float(bg.blurRadius)
            return (blur.outputImage ?? scaled).cropped(to: extent)
        }
    }

    // MARK: - Per-Clip Effects Pipeline (Metal + CoreImage)

    public func processClipImage(
        _ inputImage: CIImage,
        clip: Clip,
        timelineTime: Double,
        renderSize: CGSize,
        personMask: CIImage? = nil,
        bypassEffects: Bool = false
    ) -> CIImage {
        var image = inputImage

        // 0. Apply non-destructive Crop rectangle before effects & transform
        if !clip.crop.isNone {
            let ext = image.extent
            let cropX = ext.origin.x + ext.width * CGFloat(clip.crop.left)
            let cropY = ext.origin.y + ext.height * CGFloat(clip.crop.bottom)
            let cropW = max(2, ext.width * CGFloat(1.0 - clip.crop.left - clip.crop.right))
            let cropH = max(2, ext.height * CGFloat(1.0 - clip.crop.top - clip.crop.bottom))
            image = image.cropped(to: CGRect(x: cropX, y: cropY, width: cropW, height: cropH))
        }

        if !bypassEffects {
            // 1. Apply AI Person Segmentation Cutout mask if enabled
            if clip.aiBackgroundRemoval, let personMask {
                let scaledMask = personMask.transformed(
                    by: CGAffineTransform(
                        scaleX: image.extent.width / max(1, personMask.extent.width),
                        y: image.extent.height / max(1, personMask.extent.height)
                    )
                )
                let blend = CIFilter.blendWithMask()
                blend.inputImage = image
                blend.backgroundImage = CIImage(color: .clear).cropped(to: image.extent)
                blend.maskImage = scaledMask
                if let cut = blend.outputImage {
                    image = cut
                }
            }

            // 2. Apply Chroma Key via Metal kernel
            if clip.chromaKey.enabled {
                image = applyChromaKeyMetal(image: image, settings: clip.chromaKey)
            }

            // 3. Apply Color Grading & 3D LUT / Preset via zero-copy CoreImage graph (NO GPU stalls on iPhone 11!)
            let preset = FilterPreset.preset(withId: clip.filterPresetId)
            if !clip.colorGrading.isNeutral || preset != nil {
                image = applyColorGradingFast(
                    image: image,
                    grading: clip.colorGrading,
                    preset: preset,
                    filterIntensity: clip.filterIntensity
                )
            }

            // 4. Sharpen (CoreImage luminance sharpen)
            if clip.colorGrading.sharpen > 0.01 {
                let sharp = CIFilter.sharpenLuminance()
                sharp.inputImage = image
                sharp.sharpness = Float(clip.colorGrading.sharpen)
                if let out = sharp.outputImage {
                    image = out.cropped(to: image.extent)
                }
            }

            // 5. Live Metal Video FX (Shake, Glitch, Glow, VHS, Blur Pulse, Flicker)
            if clip.videoFX != .none {
                image = applyVideoFXMetal(
                    image: image,
                    type: clip.videoFX,
                    intensity: Float(clip.videoFXIntensity),
                    time: Float(timelineTime)
                )
            }

            // 6. Parametric Mask via Metal kernel
            if clip.mask.shape != .none {
                image = applyMaskMetal(image: image, mask: clip.mask)
            }
        }

        // 7. Fit to canvas + Keyframe Transform + Clip In/Out Animations + Flip
        var eval = clip.evaluatedTransform(at: timelineTime)
        if !bypassEffects {
            eval = applyClipAnimations(to: eval, clip: clip, timelineTime: timelineTime)
        }
        image = applyTransform(image: image, transform: eval, renderSize: renderSize)

        return image
    }

    /// Applies global adjustment layer grading + Video FX across the entire composited frame.
    public func applyAdjustmentLayer(
        to image: CIImage,
        clip: Clip,
        timelineTime: Double
    ) -> CIImage {
        var result = image
        let preset = FilterPreset.preset(withId: clip.filterPresetId)
        if !clip.colorGrading.isNeutral || preset != nil {
            result = applyColorGradingFast(
                image: result,
                grading: clip.colorGrading,
                preset: preset,
                filterIntensity: clip.filterIntensity
            )
        }
        if clip.videoFX != .none {
            result = applyVideoFXMetal(
                image: result,
                type: clip.videoFX,
                intensity: Float(clip.videoFXIntensity),
                time: Float(timelineTime)
            )
        }
        return result
    }

    // MARK: - Compositing & Blend Modes

    public func composite(foreground: CIImage, over background: CIImage, blendMode: BlendModeOption) -> CIImage {
        if let filterName = blendMode.ciFilterName,
           let filter = CIFilter(name: filterName) {
            filter.setValue(foreground, forKey: kCIInputImageKey)
            filter.setValue(background, forKey: kCIInputBackgroundImageKey)
            if let blended = filter.outputImage {
                return blended.cropped(to: background.extent)
            }
        }
        return foreground.composited(over: background).cropped(to: background.extent)
    }

    // MARK: - Metal Transition Compositing

    public func applyTransition(
        from fromImage: CIImage,
        to toImage: CIImage,
        type: TransitionType,
        progress: Float,
        time: Float,
        renderSize: CGSize
    ) -> CIImage {
        let extent = CGRect(origin: .zero, size: renderSize)
        guard type != .none,
              let device,
              let queue = commandQueue,
              let pipeline = transitionPipeline,
              let texA = makeTexture(from: fromImage, extent: extent, device: device),
              let texB = makeTexture(from: toImage, extent: extent, device: device),
              let outTex = makeEmptyTexture(width: Int(renderSize.width), height: Int(renderSize.height), device: device),
              let cmdBuffer = queue.makeCommandBuffer(),
              let encoder = cmdBuffer.makeComputeCommandEncoder() else {
            // Fallback dissolve
            let dissolve = CIFilter.dissolveTransition()
            dissolve.inputImage = fromImage
            dissolve.targetImage = toImage
            dissolve.time = progress
            return (dissolve.outputImage ?? toImage).cropped(to: extent)
        }

        var uniforms = MetalTransitionUniforms(type: type.shaderIndex, progress: progress, time: time)
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texA, index: 0)
        encoder.setTexture(texB, index: 1)
        encoder.setTexture(outTex, index: 2)
        encoder.setBytes(&uniforms, length: MemoryLayout<MetalTransitionUniforms>.stride, index: 0)
        dispatchThreads(encoder: encoder, pipeline: pipeline, width: outTex.width, height: outTex.height)
        encoder.endEncoding()
        cmdBuffer.commit()
        cmdBuffer.waitUntilCompleted()

        return CIImage(mtlTexture: outTex, options: [.colorSpace: colorSpace])?
            .transformed(by: CGAffineTransform(scaleX: 1, y: -1).translatedBy(x: 0, y: -renderSize.height))
            .cropped(to: extent) ?? toImage
    }

    // MARK: - Text & Sticker Rasterization

    public func renderTextClip(
        _ clip: Clip,
        timelineTime: Double,
        renderSize: CGSize
    ) -> CIImage? {
        guard let style = clip.textStyle else { return nil }
        let localTime = max(0.0, timelineTime - clip.timelineStartTime)
        let animProgress = style.animationDuration > 0
            ? min(1.0, localTime / style.animationDuration)
            : 1.0

        var displayText = style.text
        var animAlpha: CGFloat = 1.0
        var animScale: CGFloat = 1.0
        var animOffsetY: CGFloat = 0.0

        switch style.animation {
        case .none, .karaoke:
            break
        case .typewriter:
            let count = max(1, Int((Double(style.text.count) * animProgress).rounded(.up)))
            displayText = String(style.text.prefix(count))
        case .fade:
            animAlpha = CGFloat(animProgress)
        case .bounce:
            let t = animProgress
            animScale = CGFloat(t < 0.7 ? (t / 0.7) * 1.15 : 1.15 - ((t - 0.7) / 0.3) * 0.15)
        case .slideUp:
            animAlpha = CGFloat(animProgress)
            animOffsetY = CGFloat((1.0 - animProgress) * 60.0)
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)

        let uiImage = renderer.image { ctx in
            let cgCtx = ctx.cgContext
            cgCtx.setAlpha(animAlpha)

            let scaledFontSize = CGFloat(style.fontSize) * (renderSize.width / 390.0)
            let font = UIFont(name: style.fontName, size: scaledFontSize)
                ?? UIFont.systemFont(ofSize: scaledFontSize, weight: .heavy)

            let textColor = UIColor(
                red: style.textColor.red,
                green: style.textColor.green,
                blue: style.textColor.blue,
                alpha: style.textColor.alpha
            )
            let highlightColor = UIColor(
                red: style.highlightColor.red,
                green: style.highlightColor.green,
                blue: style.highlightColor.blue,
                alpha: style.highlightColor.alpha
            )
            let strokeColor = UIColor(
                red: style.strokeColor.red,
                green: style.strokeColor.green,
                blue: style.strokeColor.blue,
                alpha: style.strokeColor.alpha
            )

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center

            var attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]
            if style.strokeWidth > 0 {
                attrs[.strokeColor] = strokeColor
                attrs[.strokeWidth] = -style.strokeWidth * 2.0
            }
            if style.shadowEnabled {
                let shadow = NSShadow()
                shadow.shadowColor = UIColor.black.withAlphaComponent(0.75)
                shadow.shadowBlurRadius = CGFloat(style.shadowRadius)
                shadow.shadowOffset = CGSize(width: 0, height: 4)
                attrs[.shadow] = shadow
            }

            let attrString: NSAttributedString
            if style.animation == .karaoke {
                let mutable = NSMutableAttributedString()
                let tokens: [CaptionWord]
                if !style.captionWords.isEmpty {
                    tokens = style.captionWords
                } else {
                    let splitWords = displayText.split(separator: " ").map(String.init)
                    let step = clip.timelineDuration / Double(max(1, splitWords.count))
                    tokens = splitWords.enumerated().map { idx, w in
                        CaptionWord(text: w, startOffset: Double(idx) * step, endOffset: Double(idx + 1) * step)
                    }
                }
                for (i, word) in tokens.enumerated() {
                    var wordAttrs = attrs
                    let isActive = localTime >= word.startOffset && localTime <= word.endOffset
                    if isActive {
                        wordAttrs[.foregroundColor] = highlightColor
                        wordAttrs[.font] = UIFont(name: style.fontName, size: scaledFontSize * 1.16)
                            ?? UIFont.systemFont(ofSize: scaledFontSize * 1.16, weight: .black)
                    }
                    let suffix = (i < tokens.count - 1) ? " " : ""
                    mutable.append(NSAttributedString(string: word.text + suffix, attributes: wordAttrs))
                }
                attrString = mutable
            } else {
                attrString = NSAttributedString(string: displayText, attributes: attrs)
            }
            let bounding = attrString.boundingRect(
                with: CGSize(width: renderSize.width * 0.88, height: renderSize.height * 0.5),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                context: nil
            )

            let center = CGPoint(x: renderSize.width * 0.5, y: renderSize.height * 0.5 + animOffsetY)
            cgCtx.saveGState()
            cgCtx.translateBy(x: center.x, y: center.y)
            cgCtx.scaleBy(x: animScale, y: animScale)

            if style.backgroundPillEnabled {
                let pillRect = CGRect(
                    x: -bounding.width * 0.5 - 24,
                    y: -bounding.height * 0.5 - 14,
                    width: bounding.width + 48,
                    height: bounding.height + 28
                )
                let pillColor = UIColor(
                    red: style.backgroundPillColor.red,
                    green: style.backgroundPillColor.green,
                    blue: style.backgroundPillColor.blue,
                    alpha: style.backgroundPillColor.alpha
                )
                pillColor.setFill()
                UIBezierPath(roundedRect: pillRect, cornerRadius: 18).fill()
            }

            if abs(style.curvature) > 0.05 && !displayText.isEmpty {
                drawCurvedText(displayText, font: font, attrs: attrs, curvature: style.curvature, in: cgCtx)
            } else {
                let drawRect = CGRect(
                    x: -bounding.width * 0.5,
                    y: -bounding.height * 0.5,
                    width: bounding.width,
                    height: bounding.height
                )
                attrString.draw(in: drawRect)
            }
            cgCtx.restoreGState()
        }

        guard let ci = CIImage(image: uiImage) else { return nil }
        let eval = clip.evaluatedTransform(at: timelineTime)
        return applyTransform(image: ci, transform: eval, renderSize: renderSize)
    }

    /// Renders an emoji / sticker overlay with optional Vision face-tracking position.
    public func renderStickerClip(
        _ clip: Clip,
        timelineTime: Double,
        renderSize: CGSize,
        trackedFaceCenter: CGPoint? = nil
    ) -> CIImage? {
        guard let symbol = clip.stickerSymbol, !symbol.isEmpty else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)

        let uiImage = renderer.image { _ in
            let fontSize = renderSize.width * 0.24
            let font = UIFont.systemFont(ofSize: fontSize)
            let attr = NSAttributedString(string: symbol, attributes: [.font: font])
            let size = attr.size()
            let drawRect = CGRect(
                x: (renderSize.width - size.width) * 0.5,
                y: (renderSize.height - size.height) * 0.5,
                width: size.width,
                height: size.height
            )
            attr.draw(in: drawRect)
        }

        guard let ci = CIImage(image: uiImage) else { return nil }
        var eval = clip.evaluatedTransform(at: timelineTime)
        if clip.faceTracked, let face = trackedFaceCenter {
            eval.positionX += Double(face.x)
            eval.positionY += Double(face.y)
        }
        eval = applyClipAnimations(to: eval, clip: clip, timelineTime: timelineTime)
        return applyTransform(image: ci, transform: eval, renderSize: renderSize)
    }

    /// Zero-copy fused CoreImage color grading pipeline (runs as 1 single GPU pass with zero `waitUntilCompleted` stalls).
    private func applyColorGradingFast(
        image: CIImage,
        grading: ColorGradingParameters,
        preset: FilterPreset?,
        filterIntensity: Double
    ) -> CIImage {
        let extent = image.extent
        let pGrade = preset?.grading ?? .neutral
        let w = preset != nil ? filterIntensity : 0.0

        let brightness = grading.brightness + pGrade.brightness * w
        let contrast = grading.contrast * (1.0 + (pGrade.contrast - 1.0) * w)
        let saturation = grading.saturation * (1.0 + (pGrade.saturation - 1.0) * w)
        let exposure = grading.exposure + pGrade.exposure * w
        let highlights = grading.highlights + pGrade.highlights * w
        let shadows = grading.shadows + pGrade.shadows * w
        let temperature = grading.temperature + pGrade.temperature * w
        let tint = grading.tint + pGrade.tint * w
        let vignette = min(1.0, grading.vignette + pGrade.vignette * w)

        var out = image

        if abs(exposure) > 0.01 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = out
            f.ev = Float(exposure)
            if let res = f.outputImage { out = res }
        }

        if abs(brightness) > 0.005 || abs(contrast - 1.0) > 0.005 || abs(saturation - 1.0) > 0.005 {
            let f = CIFilter.colorControls()
            f.inputImage = out
            f.brightness = Float(brightness * 0.5)
            f.contrast = Float(contrast)
            f.saturation = Float(saturation)
            if let res = f.outputImage { out = res }
        }

        if abs(highlights) > 0.01 || abs(shadows) > 0.01 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = out
            f.highlightAmount = Float(1.0 - max(0.0, -highlights))
            f.shadowAmount = Float(shadows)
            if let res = f.outputImage { out = res }
        }

        if abs(temperature) > 0.01 || abs(tint) > 0.01 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = out
            f.neutral = CIVector(x: CGFloat(6500.0 - temperature * 2600.0), y: CGFloat(tint * 80.0))
            f.targetNeutral = CIVector(x: 6500, y: 0)
            if let res = f.outputImage { out = res }
        }

        if vignette > 0.01 {
            let f = CIFilter.vignette()
            f.inputImage = out
            f.intensity = Float(vignette * 2.0)
            f.radius = Float(1.2)
            if let res = f.outputImage { out = res }
        }

        return out.cropped(to: extent)
    }

    private func drawCurvedText(
        _ text: String,
        font: UIFont,
        attrs: [NSAttributedString.Key: Any],
        curvature: Double,
        in ctx: CGContext
    ) {
        let chars = Array(text)
        let radius = CGFloat(420.0 / max(0.15, abs(curvature)))
        let direction: CGFloat = curvature >= 0 ? 1.0 : -1.0
        let totalAngle = CGFloat(chars.count) * (font.pointSize * 0.62) / radius
        var currentAngle = -totalAngle * 0.5

        for ch in chars {
            let str = NSAttributedString(string: String(ch), attributes: attrs)
            let size = str.size()
            let charAngle = (size.width / radius)
            let midAngle = currentAngle + charAngle * 0.5

            ctx.saveGState()
            ctx.translateBy(x: 0, y: direction * radius)
            ctx.rotate(by: direction * midAngle)
            ctx.translateBy(x: -size.width * 0.5, y: -direction * radius - size.height * 0.5)
            str.draw(at: .zero)
            ctx.restoreGState()

            currentAngle += charAngle
        }
    }

    // MARK: - Private Metal Kernel Dispatchers

    private func applyColorGradingMetal(
        image: CIImage,
        grading: ColorGradingParameters,
        preset: FilterPreset?,
        filterIntensity: Double,
        time: Float
    ) -> CIImage {
        let extent = image.extent
        guard let device,
              let queue = commandQueue,
              let pipeline = colorGradePipeline,
              let inTex = makeTexture(from: image, extent: extent, device: device),
              let outTex = makeEmptyTexture(width: inTex.width, height: inTex.height, device: device),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return image
        }

        let pGrade = preset?.grading ?? .neutral
        let w = Float(preset != nil ? filterIntensity : 0.0)

        var uniforms = MetalColorGradingUniforms(
            brightness: Float(grading.brightness) + Float(pGrade.brightness) * w,
            contrast: Float(grading.contrast) * (1.0 + (Float(pGrade.contrast) - 1.0) * w),
            saturation: Float(grading.saturation) * (1.0 + (Float(pGrade.saturation) - 1.0) * w),
            exposure: Float(grading.exposure) + Float(pGrade.exposure) * w,
            highlights: Float(grading.highlights) + Float(pGrade.highlights) * w,
            shadows: Float(grading.shadows) + Float(pGrade.shadows) * w,
            temperature: Float(grading.temperature) + Float(pGrade.temperature) * w,
            tint: Float(grading.tint) + Float(pGrade.tint) * w,
            vignette: min(1.0, Float(grading.vignette) + Float(pGrade.vignette) * w),
            grain: min(1.0, Float(grading.grain) + Float(pGrade.grain) * w),
            time: time,
            filterIntensity: w,
            lift: preset?.colorMatrixLift ?? .zero,
            splitToneWarmth: preset?.splitToneWarmth ?? 0.0,
            gain: preset?.colorMatrixGain ?? SIMD3<Float>(1, 1, 1)
        )

        enc.setComputePipelineState(pipeline)
        enc.setTexture(inTex, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<MetalColorGradingUniforms>.stride, index: 0)
        dispatchThreads(encoder: enc, pipeline: pipeline, width: outTex.width, height: outTex.height)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        return ciImage(from: outTex, matching: extent) ?? image
    }

    private func applyChromaKeyMetal(image: CIImage, settings: ChromaKeySettings) -> CIImage {
        let extent = image.extent
        guard let device,
              let queue = commandQueue,
              let pipeline = chromaKeyPipeline,
              let inTex = makeTexture(from: image, extent: extent, device: device),
              let outTex = makeEmptyTexture(width: inTex.width, height: inTex.height, device: device),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return image
        }

        var uniforms = MetalChromaKeyUniforms(
            keyColor: SIMD3<Float>(settings.keyColorRed, settings.keyColorGreen, settings.keyColorBlue),
            intensity: settings.intensity,
            shadowTolerance: settings.shadowTolerance
        )

        enc.setComputePipelineState(pipeline)
        enc.setTexture(inTex, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<MetalChromaKeyUniforms>.stride, index: 0)
        dispatchThreads(encoder: enc, pipeline: pipeline, width: outTex.width, height: outTex.height)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        return ciImage(from: outTex, matching: extent) ?? image
    }

    private func applyMaskMetal(image: CIImage, mask: MaskSettings) -> CIImage {
        let extent = image.extent
        guard let device,
              let queue = commandQueue,
              let pipeline = maskPipeline,
              let inTex = makeTexture(from: image, extent: extent, device: device),
              let outTex = makeEmptyTexture(width: inTex.width, height: inTex.height, device: device),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return image
        }

        var uniforms = MetalMaskUniforms(
            shape: mask.shape.shaderIndex,
            centerX: Float(mask.centerX),
            centerY: Float(mask.centerY),
            radiusX: Float(mask.radiusX),
            radiusY: Float(mask.radiusY),
            rotationRad: Float(mask.rotation * .pi / 180.0),
            feather: Float(mask.feather),
            inverted: mask.inverted ? 1 : 0
        )

        enc.setComputePipelineState(pipeline)
        enc.setTexture(inTex, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<MetalMaskUniforms>.stride, index: 0)
        dispatchThreads(encoder: enc, pipeline: pipeline, width: outTex.width, height: outTex.height)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        return ciImage(from: outTex, matching: extent) ?? image
    }

    private func applyVideoFXMetal(image: CIImage, type: VideoFXType, intensity: Float, time: Float) -> CIImage {
        let extent = image.extent
        guard type != .none,
              let device,
              let queue = commandQueue,
              let pipeline = videoFXPipeline,
              let inTex = makeTexture(from: image, extent: extent, device: device),
              let outTex = makeEmptyTexture(width: inTex.width, height: inTex.height, device: device),
              let cmd = queue.makeCommandBuffer(),
              let enc = cmd.makeComputeCommandEncoder() else {
            return image
        }

        var uniforms = MetalVideoFXUniforms(type: type.shaderIndex, intensity: intensity, time: time)
        enc.setComputePipelineState(pipeline)
        enc.setTexture(inTex, index: 0)
        enc.setTexture(outTex, index: 1)
        enc.setBytes(&uniforms, length: MemoryLayout<MetalVideoFXUniforms>.stride, index: 0)
        dispatchThreads(encoder: enc, pipeline: pipeline, width: outTex.width, height: outTex.height)
        enc.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        return ciImage(from: outTex, matching: extent) ?? image
    }

    private func applyClipAnimations(to base: ClipTransform, clip: Clip, timelineTime: Double) -> ClipTransform {
        var t = base
        let localTime = max(0.0, timelineTime - clip.timelineStartTime)
        let dur = min(clip.animationDuration, clip.timelineDuration * 0.5)
        guard dur > 0.02 else { return t }

        if clip.animationIn != .none && localTime < dur {
            let p = min(max(localTime / dur, 0.0), 1.0)
            let eased = 1.0 - pow(1.0 - p, 3.0)
            applySingleAnimation(clip.animationIn, progress: eased, rawProgress: p, isOut: false, to: &t)
        }

        let remaining = clip.timelineDuration - localTime
        if clip.animationOut != .none && remaining < dur {
            let p = min(max(1.0 - remaining / dur, 0.0), 1.0)
            let eased = p * p * p
            applySingleAnimation(clip.animationOut, progress: eased, rawProgress: p, isOut: true, to: &t)
        }
        return t
    }

    private func applySingleAnimation(
        _ anim: ClipAnimationPreset,
        progress: Double,
        rawProgress: Double,
        isOut: Bool,
        to t: inout ClipTransform
    ) {
        let factor = isOut ? (1.0 - progress) : progress
        switch anim {
        case .none:
            break
        case .fade:
            t.opacity *= factor
        case .zoomIn:
            t.scale *= (0.45 + 0.55 * factor)
            t.opacity *= min(1.0, factor * 1.4)
        case .zoomOut:
            t.scale *= (1.55 - 0.55 * factor)
            t.opacity *= min(1.0, factor * 1.4)
        case .slideUp:
            t.positionY += (1.0 - factor) * 0.85
            t.opacity *= min(1.0, factor * 1.3)
        case .bounce:
            let overshoot = sin(rawProgress * .pi) * 0.18
            t.scale *= (0.6 + 0.4 * factor + overshoot)
        case .shake:
            let damp = 1.0 - rawProgress
            t.positionX += sin(rawProgress * .pi * 6.0) * 0.08 * damp
            t.rotation += cos(rawProgress * .pi * 6.0) * 5.0 * damp
        case .spin:
            t.rotation += (1.0 - factor) * 180.0
            t.scale *= (0.5 + 0.5 * factor)
        }
    }

    private func applyTransform(image: CIImage, transform: ClipTransform, renderSize: CGSize) -> CIImage {
        let imgExtent = image.extent
        guard imgExtent.width > 0, imgExtent.height > 0 else { return image }

        let fitScale = min(renderSize.width / imgExtent.width, renderSize.height / imgExtent.height)
        let totalScale = fitScale * CGFloat(transform.scale)
        let scaleX = transform.flipHorizontal ? -totalScale : totalScale
        let scaleY = transform.flipVertical ? -totalScale : totalScale
        let rad = CGFloat(-transform.rotation * .pi / 180.0)
        let tx = renderSize.width * 0.5 + CGFloat(transform.positionX) * renderSize.width * 0.5
        let ty = renderSize.height * 0.5 - CGFloat(transform.positionY) * renderSize.height * 0.5

        var affine = CGAffineTransform(translationX: -imgExtent.midX, y: -imgExtent.midY)
        affine = affine.concatenating(CGAffineTransform(scaleX: scaleX, y: scaleY))
        affine = affine.concatenating(CGAffineTransform(rotationAngle: rad))
        affine = affine.concatenating(CGAffineTransform(translationX: tx, y: ty))

        var transformed = image.transformed(by: affine)
        if transform.opacity < 0.999 {
            let alphaFilter = CIFilter.colorMatrix()
            alphaFilter.inputImage = transformed
            alphaFilter.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(transform.opacity))
            if let out = alphaFilter.outputImage {
                transformed = out
            }
        }
        return transformed
    }

    // MARK: - Texture Utilities

    private func makeTexture(from image: CIImage, extent: CGRect, device: MTLDevice) -> MTLTexture? {
        let w = max(1, Int(extent.width.rounded()))
        let h = max(1, Int(extent.height.rounded()))
        guard let tex = makeEmptyTexture(width: w, height: h, device: device),
              let cmd = commandQueue?.makeCommandBuffer() else { return nil }
        let shifted = image.transformed(by: CGAffineTransform(translationX: -extent.origin.x, y: -extent.origin.y))
        ciContext.render(
            shifted,
            to: tex,
            commandBuffer: cmd,
            bounds: CGRect(x: 0, y: 0, width: w, height: h),
            colorSpace: colorSpace
        )
        cmd.commit()
        cmd.waitUntilCompleted()
        return tex
    }

    private func makeEmptyTexture(width: Int, height: Int, device: MTLDevice) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: max(1, width),
            height: max(1, height),
            mipmapped: false
        )
        desc.usage = [.shaderRead, .shaderWrite, .renderTarget]
        desc.storageMode = .private
        return device.makeTexture(descriptor: desc)
    }

    private func ciImage(from texture: MTLTexture, matching extent: CGRect) -> CIImage? {
        guard let raw = CIImage(mtlTexture: texture, options: [.colorSpace: colorSpace]) else { return nil }
        return raw.transformed(by: CGAffineTransform(translationX: extent.origin.x, y: extent.origin.y))
    }

    private func dispatchThreads(encoder: MTLComputeCommandEncoder, pipeline: MTLComputePipelineState, width: Int, height: Int) {
        let w = pipeline.threadExecutionWidth
        let h = max(1, pipeline.maxTotalThreadsPerThreadgroup / w)
        let threadsPerGroup = MTLSize(width: w, height: h, depth: 1)
        let threadsPerGrid = MTLSize(width: width, height: height, depth: 1)
        encoder.dispatchThreads(threadsPerGrid, threadsPerThreadgroup: threadsPerGroup)
    }
}
