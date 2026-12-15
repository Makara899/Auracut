#include <metal_stdlib>
using namespace metal;

// MARK: - Uniform Structs (Shared with MetalRenderEngine.swift)

struct ColorGradingUniforms {
    float brightness;
    float contrast;
    float saturation;
    float exposure;
    float highlights;
    float shadows;
    float temperature;
    float tint;
    float vignette;
    float grain;
    float time;
    float filterIntensity;
    float3 lift;
    float splitToneWarmth;
    float3 gain;
    float padding;
};

struct ChromaKeyUniforms {
    float3 keyColor;
    float intensity;
    float shadowTolerance;
    float3 padding;
};

struct MaskUniforms {
    int shape;        // 0=none, 1=linear, 2=mirror, 3=circle, 4=rect, 5=heart, 6=star
    float centerX;
    float centerY;
    float radiusX;
    float radiusY;
    float rotationRad;
    float feather;
    int inverted;
};

struct TransitionUniforms {
    int type;         // 1=dissolve, 2=whiteFlash, 3=blackFade, 4=slideL, 5=slideR, 6=whipPan, 7=spin, 8=glitch, 9=zoomIn, 10=zoomOut
    float progress;   // 0.0 ... 1.0
    float time;
    float padding;
};

struct VideoFXUniforms {
    int type;         // 1=shake, 2=rgbGlitch, 3=neonGlow, 4=vhs, 5=blurPulse, 6=filmFlicker
    float intensity;  // 0.0 ... 1.0
    float time;
    float padding;
};

// MARK: - Helpers

inline float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

inline float3 rgbToYCbCr(float3 c) {
    float y  =  0.299 * c.r + 0.587 * c.g + 0.114 * c.b;
    float cb = -0.168736 * c.r - 0.331264 * c.g + 0.5 * c.b;
    float cr =  0.5 * c.r - 0.418688 * c.g - 0.081312 * c.b;
    return float3(y, cb, cr);
}

// MARK: - Full-Screen Quad Display Shaders (for MTKView)

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
};

vertex VertexOut auracutQuadVertex(uint vertexID [[vertex_id]]) {
    constexpr float2 positions[4] = {
        float2(-1.0, -1.0),
        float2( 1.0, -1.0),
        float2(-1.0,  1.0),
        float2( 1.0,  1.0)
    };
    constexpr float2 texCoords[4] = {
        float2(0.0, 1.0),
        float2(1.0, 1.0),
        float2(0.0, 0.0),
        float2(1.0, 0.0)
    };

    VertexOut out;
    out.position = float4(positions[vertexID], 0.0, 1.0);
    out.texCoord = texCoords[vertexID];
    return out;
}

fragment float4 auracutQuadFragment(
    VertexOut in [[stage_in]],
    texture2d<float, access::sample> colorTexture [[texture(0)]]
) {
    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    return colorTexture.sample(s, in.texCoord);
}

// MARK: - 1. Color Grading, LUT Lift/Gain, Vignette & Film Grain Kernel

kernel void auracutColorGradeKernel(
    texture2d<float, access::read> inTexture [[texture(0)]],
    texture2d<float, access::write> outTexture [[texture(1)]],
    constant ColorGradingUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) {
        return;
    }

    float4 src = inTexture.read(gid);
    float3 c = src.rgb;

    // Exposure (EV)
    c *= exp2(u.exposure);

    // Brightness
    c += float3(u.brightness);

    // Contrast around mid-gray
    c = (c - 0.5) * u.contrast + 0.5;

    // Temperature & Tint
    c.r += u.temperature * 0.14;
    c.b -= u.temperature * 0.14;
    c.g -= u.tint * 0.10;
    c.r += u.tint * 0.05;
    c.b += u.tint * 0.05;

    // Highlights & Shadows tonal curve
    float luma = dot(c, float3(0.2126, 0.7152, 0.0722));
    float shadowMask = clamp(1.0 - smoothstep(0.0, 0.55, luma), 0.0, 1.0);
    float highlightMask = clamp(smoothstep(0.45, 1.0, luma), 0.0, 1.0);
    c += shadowMask * u.shadows * 0.35;
    c += highlightMask * u.highlights * 0.35;

    // Saturation
    float postLuma = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = mix(float3(postLuma), c, u.saturation);

    // 3D LUT / Lift-Gain & Split-Tone blending
    if (u.filterIntensity > 0.001) {
        float3 graded = (c + u.lift) * u.gain;
        float3 warmTint = float3(1.0 + 0.12 * u.splitToneWarmth, 1.0, 1.0 - 0.12 * u.splitToneWarmth);
        float3 coolTint = float3(1.0 - 0.10 * u.splitToneWarmth, 1.0 + 0.04 * u.splitToneWarmth, 1.0 + 0.12 * u.splitToneWarmth);
        graded *= mix(coolTint, warmTint, smoothstep(0.25, 0.75, postLuma));
        c = mix(c, graded, clamp(u.filterIntensity, 0.0, 1.0));
    }

    // Vignette
    float2 uv = float2(gid) / float2(max(1u, outTexture.get_width()), max(1u, outTexture.get_height()));
    if (u.vignette > 0.001) {
        float dist = distance(uv, float2(0.5, 0.5));
        float vig = smoothstep(0.82, 0.25, dist * (1.0 + u.vignette * 0.75));
        c *= mix(1.0, vig, u.vignette);
    }

    // Procedural Film Grain
    if (u.grain > 0.001) {
        float noise = hash12(float2(gid) + float2(u.time * 131.7, u.time * 79.3)) - 0.5;
        c += noise * u.grain * 0.18;
    }

    outTexture.write(float4(clamp(c, 0.0, 1.0), src.a), gid);
}

// MARK: - 2. Chroma Key Kernel

kernel void auracutChromaKeyKernel(
    texture2d<float, access::read> inTexture [[texture(0)]],
    texture2d<float, access::write> outTexture [[texture(1)]],
    constant ChromaKeyUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) {
        return;
    }

    float4 src = inTexture.read(gid);
    float3 pixelYCC = rgbToYCbCr(src.rgb);
    float3 keyYCC = rgbToYCbCr(u.keyColor);

    float chromaDist = distance(pixelYCC.yz, keyYCC.yz);
    float lumaDiff = abs(pixelYCC.x - keyYCC.x);

    float threshold = max(0.02, u.intensity * 0.45);
    float smoothness = max(0.02, u.shadowTolerance * 0.35 + 0.04);

    float mask = smoothstep(threshold, threshold + smoothness, chromaDist + lumaDiff * (1.0 - u.shadowTolerance) * 0.25);

    // Subtle green/key spill suppression on edge pixels
    float spill = 1.0 - smoothstep(threshold, threshold + smoothness * 1.8, chromaDist);
    float luma = dot(src.rgb, float3(0.299, 0.587, 0.114));
    float3 despilled = mix(src.rgb, float3(luma), spill * 0.45);

    outTexture.write(float4(despilled, src.a * mask), gid);
}

// MARK: - 3. Parametric Shape Mask Kernel

inline float sdHeart(float2 p) {
    p.x = abs(p.x);
    if (p.y + p.x > 1.0) {
        return sqrt(dot(p - float2(0.25, 0.75), p - float2(0.25, 0.75))) - sqrt(2.0) / 4.0;
    }
    float2 q1 = p - float2(0.0, 1.0);
    float2 q2 = p - 0.5 * max(p.x + p.y, 0.0);
    return sqrt(min(dot(q1, q1), dot(q2, q2))) * sign(p.x - p.y);
}

inline float sdStar5(float2 p, float r, float rf) {
    const float2 k1 = float2(0.809016994375, -0.587785252292);
    const float2 k2 = float2(-k1.x, k1.y);
    p.x = abs(p.x);
    p -= 2.0 * max(dot(k1, p), 0.0) * k1;
    p -= 2.0 * max(dot(k2, p), 0.0) * k2;
    p.x = abs(p.x);
    p.y -= r;
    float2 ba = rf * float2(-k1.y, k1.x) - float2(0.0, 1.0);
    float h = clamp(dot(p, ba) / dot(ba, ba), 0.0, r);
    return length(p - ba * h) * sign(p.y * ba.x - p.x * ba.y);
}

kernel void auracutMaskKernel(
    texture2d<float, access::read> inTexture [[texture(0)]],
    texture2d<float, access::write> outTexture [[texture(1)]],
    constant MaskUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) {
        return;
    }

    float4 src = inTexture.read(gid);
    if (u.shape == 0) {
        outTexture.write(src, gid);
        return;
    }

    float2 size = float2(max(1u, outTexture.get_width()), max(1u, outTexture.get_height()));
    float2 uv = float2(gid) / size;
    float2 p = uv - float2(u.centerX, u.centerY);

    float cs = cos(-u.rotationRad);
    float sn = sin(-u.rotationRad);
    p = float2(p.x * cs - p.y * sn, p.x * sn + p.y * cs);

    float d = 0.0;
    float2 rad = max(float2(0.01), float2(u.radiusX, u.radiusY));

    switch (u.shape) {
        case 1: // Linear split
            d = p.y;
            break;
        case 2: // Mirror strip
            d = abs(p.y) - rad.y;
            break;
        case 3: { // Circle / Ellipse
            float2 q = p / rad;
            d = (length(q) - 1.0) * min(rad.x, rad.y);
            break;
        }
        case 4: { // Rectangle
            float2 q = abs(p) - rad;
            d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0);
            break;
        }
        case 5: { // Heart
            float2 q = float2(p.x / rad.x, -p.y / rad.y + 0.45) * 0.9;
            d = sdHeart(q) * min(rad.x, rad.y);
            break;
        }
        case 6: { // 5-Point Star
            float2 q = float2(p.x / rad.x, -p.y / rad.y);
            d = sdStar5(q, 0.95, 0.45) * min(rad.x, rad.y);
            break;
        }
        default:
            d = -1.0;
            break;
    }

    float feather = max(0.002, u.feather);
    float alpha = 1.0 - smoothstep(-feather, feather, d);
    if (u.inverted != 0) {
        alpha = 1.0 - alpha;
    }

    outTexture.write(float4(src.rgb, src.a * clamp(alpha, 0.0, 1.0)), gid);
}

// MARK: - 4. Metal-Accelerated Video Transitions Kernel

kernel void auracutTransitionKernel(
    texture2d<float, access::sample> fromTex [[texture(0)]],
    texture2d<float, access::sample> toTex [[texture(1)]],
    texture2d<float, access::write> outTex [[texture(2)]],
    constant TransitionUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) {
        return;
    }

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 size = float2(max(1u, outTex.get_width()), max(1u, outTex.get_height()));
    float2 uv = (float2(gid) + 0.5) / size;
    float p = clamp(u.progress, 0.0, 1.0);

    float4 result = float4(0.0, 0.0, 0.0, 1.0);

    switch (u.type) {
        case 1: { // Cross Dissolve
            result = mix(fromTex.sample(s, uv), toTex.sample(s, uv), p);
            break;
        }
        case 2: { // White Flash
            float flash = sin(p * 3.14159265);
            float4 base = (p < 0.5) ? fromTex.sample(s, uv) : toTex.sample(s, uv);
            result = mix(base, float4(1.0, 1.0, 1.0, 1.0), flash);
            break;
        }
        case 3: { // Black Fade
            if (p < 0.5) {
                result = mix(fromTex.sample(s, uv), float4(0.0, 0.0, 0.0, 1.0), p * 2.0);
            } else {
                result = mix(float4(0.0, 0.0, 0.0, 1.0), toTex.sample(s, uv), (p - 0.5) * 2.0);
            }
            break;
        }
        case 4: { // Slide Left
            float2 fromUV = uv + float2(p, 0.0);
            float2 toUV = uv + float2(p - 1.0, 0.0);
            result = (uv.x < 1.0 - p) ? fromTex.sample(s, fromUV) : toTex.sample(s, toUV);
            break;
        }
        case 5: { // Slide Right
            float2 fromUV = uv - float2(p, 0.0);
            float2 toUV = uv - float2(p - 1.0, 0.0);
            result = (uv.x > p) ? fromTex.sample(s, fromUV) : toTex.sample(s, toUV);
            break;
        }
        case 6: { // Whip Pan Blur
            float blurStrength = sin(p * 3.14159265) * 0.06;
            float4 accum = float4(0.0);
            for (int i = -4; i <= 4; i++) {
                float2 offset = float2(float(i) * blurStrength / 4.0, 0.0);
                float4 cA = fromTex.sample(s, uv + offset + float2(p * 0.5, 0.0));
                float4 cB = toTex.sample(s, uv + offset - float2((1.0 - p) * 0.5, 0.0));
                accum += mix(cA, cB, p);
            }
            result = accum / 9.0;
            break;
        }
        case 7: { // Spin
            float angle = sin(p * 3.14159265) * 3.14159265;
            float2 centered = uv - 0.5;
            float cs = cos(angle), sn = sin(angle);
            float2 rotUV = float2(centered.x * cs - centered.y * sn, centered.x * sn + centered.y * cs) + 0.5;
            result = mix(fromTex.sample(s, rotUV), toTex.sample(s, rotUV), p);
            break;
        }
        case 8: { // Glitch RGB Split
            float intensity = sin(p * 3.14159265);
            float lineNoise = hash12(float2(floor(uv.y * 40.0), floor(u.time * 30.0))) - 0.5;
            float2 shift = float2(lineNoise * 0.09 * intensity, 0.0);
            float2 rgbOffset = float2(0.025 * intensity, 0.0);
            float4 a = float4(
                fromTex.sample(s, uv + shift + rgbOffset).r,
                fromTex.sample(s, uv + shift).g,
                fromTex.sample(s, uv + shift - rgbOffset).b,
                1.0
            );
            float4 b = float4(
                toTex.sample(s, uv - shift + rgbOffset).r,
                toTex.sample(s, uv - shift).g,
                toTex.sample(s, uv - shift - rgbOffset).b,
                1.0
            );
            result = mix(a, b, p);
            break;
        }
        case 9: { // Zoom In
            float scaleA = 1.0 + p * 0.8;
            float scaleB = 0.5 + p * 0.5;
            float2 uvA = (uv - 0.5) / scaleA + 0.5;
            float2 uvB = (uv - 0.5) / scaleB + 0.5;
            result = mix(fromTex.sample(s, uvA), toTex.sample(s, uvB), p);
            break;
        }
        case 10: { // Zoom Out
            float scaleA = max(0.2, 1.0 - p * 0.5);
            float scaleB = 1.8 - p * 0.8;
            float2 uvA = (uv - 0.5) / scaleA + 0.5;
            float2 uvB = (uv - 0.5) / scaleB + 0.5;
            result = mix(fromTex.sample(s, uvA), toTex.sample(s, uvB), p);
            break;
        }
        default: {
            result = (p < 0.5) ? fromTex.sample(s, uv) : toTex.sample(s, uv);
            break;
        }
    }

    outTex.write(result, gid);
}

// MARK: - 5. Live Metal Video FX Kernel (Shake, RGB Glitch, Neon Glow, VHS, Blur Pulse, Flicker)

kernel void auracutVideoFXKernel(
    texture2d<float, access::sample> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant VideoFXUniforms &u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outTex.get_width() || gid.y >= outTex.get_height()) {
        return;
    }

    constexpr sampler s(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
    float2 size = float2(max(1u, outTex.get_width()), max(1u, outTex.get_height()));
    float2 uv = (float2(gid) + 0.5) / size;
    float amt = clamp(u.intensity, 0.0, 1.0);
    float4 color = inTex.sample(s, uv);

    switch (u.type) {
        case 1: { // Camera Shake
            float sx = sin(u.time * 38.0) * 0.018 * amt;
            float sy = cos(u.time * 47.0) * 0.018 * amt;
            float zoom = 1.0 + 0.06 * amt;
            float2 suv = (uv - 0.5) / zoom + 0.5 + float2(sx, sy);
            color = inTex.sample(s, suv);
            break;
        }
        case 2: { // RGB Chromatic Glitch
            float band = hash12(float2(floor(uv.y * 28.0), floor(u.time * 24.0))) - 0.5;
            float2 shift = float2(band * 0.045 * amt, 0.0);
            float2 split = float2(0.014 * amt, 0.0);
            color = float4(
                inTex.sample(s, uv + shift + split).r,
                inTex.sample(s, uv + shift).g,
                inTex.sample(s, uv + shift - split).b,
                color.a
            );
            break;
        }
        case 3: { // Neon Glow / Bloom
            float4 bloom = float4(0.0);
            float rad = 0.006 * amt;
            for (int x = -2; x <= 2; x++) {
                for (int y = -2; y <= 2; y++) {
                    float4 sampleC = inTex.sample(s, uv + float2(float(x), float(y)) * rad);
                    float lum = dot(sampleC.rgb, float3(0.2126, 0.7152, 0.0722));
                    bloom += sampleC * smoothstep(0.55, 1.0, lum);
                }
            }
            bloom /= 25.0;
            color.rgb = clamp(color.rgb + bloom.rgb * amt * 1.45, 0.0, 1.0);
            break;
        }
        case 4: { // VHS Scanlines & Color Bleed
            float scanline = sin(uv.y * size.y * 1.4) * 0.08 * amt;
            float jitter = (hash12(float2(floor(uv.y * 120.0), floor(u.time * 20.0))) - 0.5) * 0.008 * amt;
            float4 rC = inTex.sample(s, uv + float2(0.006 * amt + jitter, 0.0));
            float4 gC = inTex.sample(s, uv + float2(jitter, 0.0));
            float4 bC = inTex.sample(s, uv - float2(0.006 * amt - jitter, 0.0));
            float grain = (hash12(float2(gid) + float2(u.time * 91.0, u.time * 53.0)) - 0.5) * 0.14 * amt;
            color = float4(clamp(float3(rC.r, gC.g, bC.b) - scanline + grain, 0.0, 1.0), color.a);
            break;
        }
        case 5: { // Blur Pulse
            float pulse = (0.5 + 0.5 * sin(u.time * 5.0)) * 0.012 * amt;
            float4 accum = float4(0.0);
            for (int x = -2; x <= 2; x++) {
                for (int y = -2; y <= 2; y++) {
                    accum += inTex.sample(s, uv + float2(float(x), float(y)) * pulse);
                }
            }
            color = accum / 25.0;
            break;
        }
        case 6: { // Film Flicker
            float flick = 1.0 + (hash12(float2(floor(u.time * 18.0), 1.37)) - 0.5) * 0.35 * amt;
            color.rgb = clamp(color.rgb * flick, 0.0, 1.0);
            break;
        }
        default:
            break;
    }

    outTex.write(color, gid);
}
