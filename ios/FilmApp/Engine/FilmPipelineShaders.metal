#include <metal_stdlib>
using namespace metal;

// =============================================================================
// FilmApp Metal Physical Film Simulation Pipeline (FP16/FP32 Linear Scene-Referred)
// Every field in FilmUniforms is strictly 16-byte aligned (float4 / int4 / uint4)
// so Swift SIMD4<Float>/SIMD4<Int32>/SIMD4<UInt32> layout matches byte-for-byte.
// =============================================================================

struct FilmUniforms {
    // 0..2: Stage 2 Fixed Film White Balance 3x3
    float4 wbRow0;
    float4 wbRow1;
    float4 wbRow2;

    // 3: Optics A (distortionK1, vignetteStrength, bloomStrength, focalLengthMM)
    float4 opticsA;
    // 4: Optics B (apertureF, focusDistanceM, gyroMotionX, gyroMotionY)
    float4 opticsB;
    // 5: Flags A (enableOptics, hasExtraExposure, enableHalation, enableGrain)
    int4 flagsA;

    // 6: Stage 4 exposureGainRGB.xyz, lightLeakEV.w
    float4 exposureAndLeak;
    // 7: Stage 4 extraExposureGainRGB.xyz, 0
    float4 extraExposureGain;

    // 8: Stage 5 halationTint.xyz, halationStrength.w
    float4 halationParams;

    // 9..11: Stage 6 Spectral matrix 3x3
    float4 specRow0;
    float4 specRow1;
    float4 specRow2;

    // 12: Curve bounds (logHRef, logHMin, logHMax, adjacencyBoost)
    float4 curveBounds;
    // 13: Flags B (isBW, isSlide, outputMode, curveSize)
    int4 flagsB;

    // 14..16: DIR coupler matrix 3x3
    float4 dirRow0;
    float4 dirRow1;
    float4 dirRow2;

    // 17: dRefRGB.xyz, 0
    float4 dRefRGB;
    // 18: dMinRGB.xyz, 0
    float4 dMinRGB;

    // 19: grainSigmaRGB.xyz, grainVarNorm.w
    float4 grainSigmaAndNorm;
    // 20: (grainClumpPx, grainDensityGamma, bwContrastGrade, printExposureBias)
    float4 grainAndOutputParams;

    // 21: Seeds & tile geometry (grainSeed, lightLeakSeed, fullWidth, fullHeight)
    uint4 seedsAndFullSize;
    // 22: (tileOffsetX, tileOffsetY, 0, 0)
    uint4 tileOffset;

    // 23: Calibration bias EV .xyz, 0
    float4 calBiasEV;
    // 24: Calibration contrast .xyz, 0
    float4 calContrast;
    // 25..27: Calibration color matrix 3x3
    float4 calRow0;
    float4 calRow1;
    float4 calRow2;

    // 28: Optics C (distortionK2, chromaticAberration, bokehSwirl, bokehSoftness)
    float4 opticsC;
    // 29: Optics D (edgeSoftness, isFisheye, isPinhole, apertureBlades)
    float4 opticsD;
};

struct BlurParams {
    float4 params; // x = sigmaPx, y = radiusPx, z = horizontal (0 or 1), w = unused
};

static inline float3 mulMat3(float4 r0, float4 r1, float4 r2, float3 v) {
    return float3(dot(r0.xyz, v), dot(r1.xyz, v), dot(r2.xyz, v));
}

static inline float3 linearToSRGB(float3 lin) {
    float3 x = clamp(lin, 0.0f, 1.0f);
    float3 low = x * 12.92f;
    float3 high = 1.055f * pow(max(x, float3(1e-8f)), float3(1.0f / 2.4f)) - 0.055f;
    return select(high, low, x <= float3(0.0031308f));
}

static inline uint pcgHash(uint v) {
    uint state = v * 747796405u + 2891336453u;
    uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
    return (word >> 22u) ^ word;
}

static inline float hashUniform01(uint x, uint y, uint channel, uint seed) {
    uint h = pcgHash(x ^ pcgHash(y ^ pcgHash(channel ^ pcgHash(seed))));
    return (float(h) + 0.5f) / 4294967296.0f;
}

static inline float hashNormal(uint x, uint y, uint channel, uint seed) {
    float u1 = max(hashUniform01(x, y, channel * 2u, seed), 1e-7f);
    float u2 = hashUniform01(x, y, channel * 2u + 1u, seed);
    return sqrt(-2.0f * log(u1)) * cos(6.28318530718f * u2);
}

static inline float sampleCurve1D(constant float* lut, uint lutSize, float logH, float logHMin, float logHMax) {
    float t = clamp((logH - logHMin) / max(logHMax - logHMin, 1e-6f), 0.0f, 1.0f);
    float idxF = t * float(lutSize - 1u);
    uint i0 = min(uint(floor(idxF)), lutSize - 1u);
    uint i1 = min(i0 + 1u, lutSize - 1u);
    float frac = idxF - float(i0);
    return mix(lut[i0], lut[i1], frac);
}

// =============================================================================
// Kernel 1: Stage 2 (Fixed WB) + Stage 3 (Optics) + Stage 4 (Exposure / Multi / Leak)
// =============================================================================
kernel void stage234_wb_optics_exposure(
    texture2d<float, access::sample> inTex [[texture(0)]],
    texture2d<float, access::sample> extraTex [[texture(1)]],
    texture2d<float, access::write> outExposed [[texture(2)]],
    constant FilmUniforms& u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outExposed.get_width() || gid.y >= outExposed.get_height()) return;

    constexpr sampler linSamp(coord::normalized, address::clamp_to_edge, filter::linear);

    float fullW = max(float(u.seedsAndFullSize.z), 1.0f);
    float fullH = max(float(u.seedsAndFullSize.w), 1.0f);
    float2 uv = float2(
        (float(gid.x + u.tileOffset.x) + 0.5f) / fullW,
        (float(gid.y + u.tileOffset.y) + 0.5f) / fullH
    );

    int enableOptics = u.flagsA.x;
    float distortionK1 = u.opticsA.x;
    float vignetteStrength = u.opticsA.y;
    float flareStrength = u.opticsA.z;
    float2 gyroMotionPx = u.opticsB.zw;
    float distortionK2 = u.opticsC.x;
    float caAmount = u.opticsC.y;
    float bokehSwirl = u.opticsC.z;
    float bokehSoftness = u.opticsC.w;
    float edgeSoftness = u.opticsD.x;
    float isPinhole = u.opticsD.z;

    float2 centered = (uv - 0.5f) * 2.0f;
    float r2 = dot(centered, centered) * 0.5f;

    float2 sampleUV = uv;
    if (enableOptics != 0 && (abs(distortionK1) > 1e-4f || abs(distortionK2) > 1e-4f)) {
        float scale = 1.0f + distortionK1 * r2 + distortionK2 * r2 * r2;
        sampleUV = 0.5f + (uv - 0.5f) * scale;
    }

    float3 rgb = float3(0.0f);
    float motionMag = length(gyroMotionPx);
    if (enableOptics != 0 && motionMag >= 0.75f) {
        int steps = clamp(int(round(motionMag * 2.0f)) | 1, 3, 15);
        float2 deltaUV = gyroMotionPx / float2(fullW, fullH);
        for (int i = 0; i < steps; ++i) {
            float t = (float(i) / float(steps - 1)) - 0.5f;
            rgb += inTex.sample(linSamp, sampleUV + deltaUV * t).rgb;
        }
        rgb /= float(steps);
    } else if (enableOptics != 0 && abs(caAmount) > 1e-5f) {
        // Lateral Chromatic Aberration (R/B radial dispersion)
        float2 uvR = 0.5f + (sampleUV - 0.5f) * (1.0f + caAmount);
        float2 uvB = 0.5f + (sampleUV - 0.5f) * (1.0f - caAmount);
        rgb.r = inTex.sample(linSamp, uvR).r;
        rgb.g = inTex.sample(linSamp, sampleUV).g;
        rgb.b = inTex.sample(linSamp, uvB).b;
    } else {
        rgb = inTex.sample(linSamp, sampleUV).rgb;
    }

    // Optical character traits: pinhole diffraction, soft-focus spherical glow, plastic edge blur, swirly tangential softness
    if (enableOptics != 0) {
        float2 pxUV = float2(1.0f / fullW, 1.0f / fullH);
        if (isPinhole > 0.5f) {
            float rad = 1.8f;
            float3 acc = rgb * 0.28f;
            acc += inTex.sample(linSamp, sampleUV + float2(rad, 0) * pxUV).rgb * 0.18f;
            acc += inTex.sample(linSamp, sampleUV + float2(-rad, 0) * pxUV).rgb * 0.18f;
            acc += inTex.sample(linSamp, sampleUV + float2(0, rad) * pxUV).rgb * 0.18f;
            acc += inTex.sample(linSamp, sampleUV + float2(0, -rad) * pxUV).rgb * 0.18f;
            rgb = acc;
        } else {
            if (bokehSoftness > 0.04f) {
                float rad = 4.5f;
                float3 glow = float3(0.0f);
                glow += inTex.sample(linSamp, sampleUV + float2(rad, 0) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(-rad, 0) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(0, rad) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(0, -rad) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(rad * 0.7f, rad * 0.7f) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(-rad * 0.7f, rad * 0.7f) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(rad * 0.7f, -rad * 0.7f) * pxUV).rgb;
                glow += inTex.sample(linSamp, sampleUV + float2(-rad * 0.7f, -rad * 0.7f) * pxUV).rgb;
                glow *= 0.125f;
                rgb = mix(rgb, glow, clamp(bokehSoftness * 0.55f, 0.0f, 0.55f));
            }
            float edgeFactor = clamp((r2 - 0.18f) / 0.82f, 0.0f, 1.0f);
            float periphStrength = max(edgeSoftness, bokehSwirl * 0.45f) * edgeFactor;
            if (periphStrength > 0.04f) {
                // Tangential swirl direction for Helios-style lenses; radial softness for plastic lenses
                float2 tang = normalize(float2(-centered.y, centered.x) + float2(1e-5f, 0.0f));
                float2 dir = (bokehSwirl > edgeSoftness) ? tang : normalize(centered + float2(1e-5f, 0.0f));
                float stepPx = 2.0f + periphStrength * 5.0f;
                float3 blur = (
                    inTex.sample(linSamp, sampleUV + dir * stepPx * pxUV).rgb +
                    inTex.sample(linSamp, sampleUV - dir * stepPx * pxUV).rgb +
                    inTex.sample(linSamp, sampleUV + dir * (stepPx * 0.5f) * pxUV).rgb +
                    inTex.sample(linSamp, sampleUV - dir * (stepPx * 0.5f) * pxUV).rgb
                ) * 0.25f;
                rgb = mix(rgb, blur, clamp(periphStrength * 0.75f, 0.0f, 0.75f));
            }
            // Optical highlight veiling glare / flare bloom
            if (flareStrength > 0.01f) {
                float radF = 6.5f;
                float3 s1 = max(inTex.sample(linSamp, sampleUV + float2(radF, radF) * pxUV).rgb - 0.9f, float3(0.0f));
                float3 s2 = max(inTex.sample(linSamp, sampleUV + float2(-radF, radF) * pxUV).rgb - 0.9f, float3(0.0f));
                float3 s3 = max(inTex.sample(linSamp, sampleUV + float2(radF, -radF) * pxUV).rgb - 0.9f, float3(0.0f));
                float3 s4 = max(inTex.sample(linSamp, sampleUV + float2(-radF, -radF) * pxUV).rgb - 0.9f, float3(0.0f));
                rgb += (s1 + s2 + s3 + s4) * (0.25f * flareStrength);
            }
        }
    }

    // Stage 2: Fixed Film White Balance (NEVER AWB)
    rgb = max(mulMat3(u.wbRow0, u.wbRow1, u.wbRow2, rgb), float3(0.0f));

    // Stage 3: Vignetting (natural cos^4 for pinhole; barrel + optical for glass lenses)
    if (enableOptics != 0 && vignetteStrength > 0.0f) {
        float vig;
        if (isPinhole > 0.5f) {
            float cos2 = 1.0f / (1.0f + 0.65f * r2);
            vig = clamp(cos2 * cos2, 0.18f, 1.0f);
        } else {
            vig = clamp(1.0f - vignetteStrength * r2 - 0.12f * vignetteStrength * r2 * r2, 0.18f, 1.0f);
        }
        rgb *= vig;
    }

    // Stage 4: Virtual exposure & reciprocity
    float3 exposed = max(rgb, float3(0.0f)) * u.exposureAndLeak.xyz;

    // Stage 4b: Multiple exposure additive sum
    if (u.flagsA.y != 0) {
        float3 extraRGB = extraTex.sample(linSamp, sampleUV).rgb;
        extraRGB = max(mulMat3(u.wbRow0, u.wbRow1, u.wbRow2, extraRGB), float3(0.0f));
        exposed += extraRGB * u.extraExposureGain.xyz;
    }

    // Stage 4c: Analytical physical back-open light leak (zero overlays)
    float leakEV = u.exposureAndLeak.w;
    if (leakEV > 0.0f) {
        uint lSeed = u.seedsAndFullSize.y;
        float edgeSide = (pcgHash(lSeed) & 1u) == 0u ? 0.0f : 1.0f;
        float dist = abs(uv.x - edgeSide);
        float freq = 1.2f + float(pcgHash(lSeed + 7u) & 1023u) / 1024.0f;
        float bandY = 0.7f + 0.3f * sin(uv.y * 3.14159265f * freq);
        float leakSpatial = exp(-dist * 5.5f) * bandY;
        float leakPower = 0.18f * pow(2.0f, leakEV);
        float3 leakTint = (u.flagsB.x != 0) ? float3(1.0f) : float3(1.0f, 0.35f, 0.08f);
        exposed += leakSpatial * leakPower * leakTint;
    }

    outExposed.write(float4(exposed, 1.0f), gid);
}

// =============================================================================
// Kernel 2: Stage 5 Halation Extract
// =============================================================================
kernel void stage5_halation_extract(
    texture2d<float, access::read> exposedTex [[texture(0)]],
    texture2d<float, access::write> excessTex [[texture(1)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= excessTex.get_width() || gid.y >= excessTex.get_height()) return;
    float3 rgb = exposedTex.read(gid).rgb;
    float lum = dot(rgb, float3(0.2126f, 0.7152f, 0.0722f));
    float ex = max(lum - 0.45f, 0.0f);
    excessTex.write(float4(ex, ex, ex, 1.0f), gid);
}

// =============================================================================
// Kernel 3: Separable Gaussian Blur
// =============================================================================
kernel void separable_gaussian_blur(
    texture2d<float, access::read> inTex [[texture(0)]],
    texture2d<float, access::write> outTex [[texture(1)]],
    constant BlurParams& bp [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    uint w = outTex.get_width();
    uint h = outTex.get_height();
    if (gid.x >= w || gid.y >= h) return;

    float sigmaPx = bp.params.x;
    int radiusPx = int(bp.params.y);
    int horizontal = int(bp.params.z);

    if (sigmaPx <= 0.15f || radiusPx <= 0) {
        outTex.write(inTex.read(gid), gid);
        return;
    }

    float invTwoSig2 = 1.0f / (2.0f * sigmaPx * sigmaPx);
    float4 acc = float4(0.0f);
    float wSum = 0.0f;

    for (int k = -radiusPx; k <= radiusPx; ++k) {
        float weight = exp(-float(k * k) * invTwoSig2);
        int sx = horizontal != 0 ? clamp(int(gid.x) + k, 0, int(w) - 1) : int(gid.x);
        int sy = horizontal != 0 ? int(gid.y) : clamp(int(gid.y) + k, 0, int(h) - 1);
        acc += inTex.read(uint2(sx, sy)) * weight;
        wSum += weight;
    }
    outTex.write(acc / max(wSum, 1e-6f), gid);
}

// =============================================================================
// Kernel 4: Stage 5 Apply Halation + Stage 6 Spectral -> H&D Curve -> DIR Couplers
// =============================================================================
kernel void stage56_halation_spectral_emulsion(
    texture2d<float, access::read> exposedTex [[texture(0)]],
    texture2d<float, access::read> halationBlurTex [[texture(1)]],
    texture2d<float, access::write> densityTex [[texture(2)]],
    constant FilmUniforms& u [[buffer(0)]],
    constant float* curveR [[buffer(1)]],
    constant float* curveG [[buffer(2)]],
    constant float* curveB [[buffer(3)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= densityTex.get_width() || gid.y >= densityTex.get_height()) return;

    float3 exposed = exposedTex.read(gid).rgb;
    if (u.flagsA.z != 0 && u.halationParams.w > 0.0f) {
        float scatter = halationBlurTex.read(gid).r;
        exposed += scatter * u.halationParams.xyz * u.halationParams.w;
    }

    float3 relExp = mulMat3(u.specRow0, u.specRow1, u.specRow2, exposed);
    float hRef = pow(10.0f, u.curveBounds.x);
    float3 hLuxS = max(relExp / 0.18f, float3(1e-7f)) * hRef;
    float3 logH = log10(hLuxS);

    uint curveSize = uint(max(u.flagsB.w, 2));
    float logHMin = u.curveBounds.y;
    float logHMax = u.curveBounds.z;

    float3 density;
    if (u.flagsB.x != 0) {
        float d = sampleCurve1D(curveR, curveSize, logH.r, logHMin, logHMax);
        density = float3(d, d, d);
    } else {
        density.r = sampleCurve1D(curveR, curveSize, logH.r, logHMin, logHMax);
        density.g = sampleCurve1D(curveG, curveSize, logH.g, logHMin, logHMax);
        density.b = sampleCurve1D(curveB, curveSize, logH.b, logHMin, logHMax);
        float3 deltaD = density - u.dRefRGB.xyz;
        density = u.dRefRGB.xyz + mulMat3(u.dirRow0, u.dirRow1, u.dirRow2, deltaD);
    }

    densityTex.write(float4(density, 1.0f), gid);
}

// =============================================================================
// Kernel 5: Stage 7 Grain White Noise Field
// =============================================================================
kernel void stage7_grain_white_noise(
    texture2d<float, access::write> noiseTex [[texture(0)]],
    constant FilmUniforms& u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= noiseTex.get_width() || gid.y >= noiseTex.get_height()) return;
    uint gx = gid.x + u.tileOffset.x;
    uint gy = gid.y + u.tileOffset.y;
    uint seed = u.seedsAndFullSize.x;
    float nShared = hashNormal(gx, gy, 0u, seed);
    float nR = hashNormal(gx, gy, 1u, seed);
    float nG = hashNormal(gx, gy, 2u, seed);
    float nB = hashNormal(gx, gy, 3u, seed);
    noiseTex.write(float4(nR, nG, nB, nShared), gid);
}

// =============================================================================
// Kernel 6: Stage 7 Density Grain + Stage 8 Print / Scanner / Slide / Negative Strip
// =============================================================================
kernel void stage78_grain_and_output(
    texture2d<float, access::read> densityTex [[texture(0)]],
    texture2d<float, access::read> filteredNoiseTex [[texture(1)]],
    texture2d<float, access::write> outSRGB [[texture(2)]],
    constant FilmUniforms& u [[buffer(0)]],
    uint2 gid [[thread_position_in_grid]]
) {
    if (gid.x >= outSRGB.get_width() || gid.y >= outSRGB.get_height()) return;

    float3 d = densityTex.read(gid).rgb;
    int isBW = u.flagsB.x;
    int processCode = u.flagsB.y; // 0 = C-41/BW, 1 = E-6 Slide, 2 = K-14 Slide, 3 = ECN-2 Cinema
    int isSlide = (processCode == 1 || processCode == 2) ? 1 : 0;
    int isK14 = (processCode == 2) ? 1 : 0;
    int isECN2 = (processCode == 3) ? 1 : 0;
    int outputMode = u.flagsB.z;

    if (u.flagsA.w != 0) {
        float4 n = filteredNoiseTex.read(gid) / max(u.grainSigmaAndNorm.w, 1e-6f);
        float gammaDep = u.grainAndOutputParams.y;
        if (isBW != 0) {
            float dNet = max(d.r - u.dMinRGB.r, 0.0f);
            float env = pow(clamp(dNet, 0.02f, 2.5f), gammaDep) * exp(-0.18f * dNet);
            float dNew = max(d.r + n.w * u.grainSigmaAndNorm.r * env, u.dMinRGB.r * 0.95f);
            d = float3(dNew);
        } else {
            float3 combined = 0.35f * float3(n.w) + 0.9367497f * n.rgb;
            float3 dNet = max(d - u.dMinRGB.xyz, float3(0.0f));
            float3 env = pow(clamp(dNet, float3(0.02f), float3(2.8f)), float3(gammaDep)) * exp(-0.16f * dNet);
            d = max(d + combined * u.grainSigmaAndNorm.xyz * env, u.dMinRGB.xyz * 0.95f);
        }
    }

    // Negative strip view (outputMode == 3)
    if (outputMode == 3 && isSlide == 0) {
        float3 trans = pow(float3(10.0f), -clamp(d, 0.0f, 4.0f));
        outSRGB.write(float4(linearToSRGB(clamp(trans * 1.8f, 0.0f, 1.0f)), 1.0f), gid);
        return;
    }

    // E-6 & K-14 Slide Positive (Bypasses Paper Print per SPEC Section 7)
    if (isSlide != 0) {
        float3 dEff = max(d - u.dMinRGB.xyz, float3(0.0f));
        if (isK14 != 0) {
            // Convert Status A density to Equivalent Neutral Density (E.N.D.) per Kodak E-88
            float3 endScale = float3(max(u.dRefRGB.g - u.dMinRGB.g, 0.05f)) / max(u.dRefRGB.xyz - u.dMinRGB.xyz, float3(0.05f));
            dEff *= endScale;
        }
        dEff *= u.calContrast.xyz;
        float projGamma = (isK14 != 0) ? 0.96f : 0.90f;
        float3 lin = pow(float3(10.0f), -dEff * projGamma);
        if (isK14 != 0) {
            float3 m = max(lin, 0.0f);
            lin = float3(
                dot(float3(1.04f, -0.02f, -0.01f), m),
                dot(float3(-0.01f, 1.02f, -0.01f), m),
                dot(float3(-0.01f, -0.02f, 1.03f), m)
            );
        }
        if (outputMode == 1) {
            lin *= float3(1.03f, 1.00f, 0.96f);
        } else if (outputMode == 2) {
            lin *= float3(0.97f, 1.00f, 1.04f);
        }
        lin = mulMat3(u.calRow0, u.calRow1, u.calRow2, lin);
        outSRGB.write(float4(linearToSRGB(clamp(lin, 0.0f, 1.0f)), 1.0f), gid);
        return;
    }

    // B&W Negative -> Variable-contrast Silver Paper / Scanner
    if (isBW != 0) {
        float deltaLogE = -(d.r - u.dRefRGB.r) + u.grainAndOutputParams.w * 0.30103f;
        float grade = clamp(u.grainAndOutputParams.z, 0.0f, 5.0f);
        float paperGamma = 1.15f + 0.44f * grade;
        float dMinP = 0.05f;
        float dMaxP = 2.15f;
        float pMid = (0.745f - dMinP) / (dMaxP - dMinP);
        float logitMid = log(pMid / (1.0f - pMid));
        float z = clamp(logitMid + (4.0f * paperGamma / (dMaxP - dMinP)) * deltaLogE, -20.0f, 20.0f);
        float dPaper = dMinP + (dMaxP - dMinP) / (1.0f + exp(-z));
        float lo = pow(10.0f, -dMaxP);
        float hi = pow(10.0f, -dMinP);
        float linG = clamp((pow(10.0f, -dPaper) - lo) / (hi - lo), 0.0f, 1.0f);
        float3 tint = (outputMode == 1) ? float3(1.02f, 1.00f, 0.95f) : ((outputMode == 2) ? float3(0.97f, 0.99f, 1.03f) : float3(1.0f));
        outSRGB.write(float4(linearToSRGB(float3(linG) * tint), 1.0f), gid);
        return;
    }

    // C-41 & ECN-2 Color Negative -> Optical RA-4 / 2383 Print or Warm/Cool Scanner
    float3 deltaD = (d - u.dRefRGB.xyz + u.calBiasEV.xyz * (0.30103f * 0.62f)) * u.calContrast.xyz;
    float3 deltaLogE = -deltaD + float3(u.grainAndOutputParams.w * 0.30103f);
    float3 lin;

    if (isECN2 != 0) {
        if (outputMode == 0) {
            float dMinP = 0.05f;
            float dMaxP = 2.45f;
            float3 paperGamma = float3(2.65f, 2.70f, 2.78f);
            float pMid = (0.745f - dMinP) / (dMaxP - dMinP);
            float logitMid = log(pMid / (1.0f - pMid));
            float3 z = clamp(float3(logitMid) + (4.0f * paperGamma / (dMaxP - dMinP)) * deltaLogE, float3(-20.0f), float3(20.0f));
            float3 dPaper = dMinP + (dMaxP - dMinP) / (1.0f + exp(-z));
            float lo = pow(10.0f, -dMaxP);
            float hi = pow(10.0f, -dMinP);
            lin = clamp((pow(float3(10.0f), -dPaper) - lo) / (hi - lo), 0.0f, 1.0f);
            lin = float3(
                dot(float3(1.05f, -0.03f, -0.02f), lin),
                dot(float3(-0.02f, 1.03f, -0.01f), lin),
                dot(float3(-0.01f, -0.02f, 1.04f), lin)
            );
        } else if (outputMode == 1) {
            float3 gammaSc = float3(1.96f, 2.00f, 2.08f);
            lin = 0.18f * pow(float3(10.0f), -deltaLogE * gammaSc);
            lin = (lin / (1.0f + 0.16f * lin)) * 1.16f;
            float3 m = max(lin, 0.0f);
            lin = float3(
                dot(float3(1.05f, -0.02f, -0.02f), m),
                dot(float3(-0.01f, 1.02f, -0.01f), m),
                dot(float3(-0.02f, -0.01f, 0.99f), m)
            );
        } else {
            float3 gammaSc = float3(1.86f, 1.90f, 1.94f);
            lin = 0.18f * pow(float3(10.0f), -deltaLogE * gammaSc);
            lin = (lin / (1.0f + 0.13f * lin)) * 1.13f;
            float3 m = max(lin, 0.0f);
            lin = float3(
                dot(float3(0.99f, -0.01f, 0.00f), m),
                dot(float3(-0.01f, 1.02f, 0.00f), m),
                dot(float3(-0.01f, -0.01f, 1.04f), m)
            );
        }
    } else if (outputMode == 0) {
        float dMinP = 0.06f;
        float dMaxP = 2.25f;
        float3 paperGamma = float3(2.25f, 2.30f, 2.38f);
        float pMid = (0.745f - dMinP) / (dMaxP - dMinP);
        float logitMid = log(pMid / (1.0f - pMid));
        float3 z = clamp(float3(logitMid) + (4.0f * paperGamma / (dMaxP - dMinP)) * deltaLogE, float3(-20.0f), float3(20.0f));
        float3 dPaper = dMinP + (dMaxP - dMinP) / (1.0f + exp(-z));
        float lo = pow(10.0f, -dMaxP);
        float hi = pow(10.0f, -dMinP);
        lin = clamp((pow(float3(10.0f), -dPaper) - lo) / (hi - lo), 0.0f, 1.0f);
        lin = float3(
            dot(float3(1.04f, -0.03f, -0.01f), lin),
            dot(float3(-0.02f, 1.04f, -0.02f), lin),
            dot(float3(-0.01f, -0.03f, 1.04f), lin)
        );
    } else if (outputMode == 1) {
        float3 gammaSc = float3(1.72f, 1.76f, 1.84f);
        lin = 0.18f * pow(float3(10.0f), -deltaLogE * gammaSc);
        lin = (lin / (1.0f + 0.18f * lin)) * 1.18f;
        float3 m = max(lin, 0.0f);
        lin = float3(
            dot(float3(1.06f, -0.02f, -0.02f), m),
            dot(float3(-0.01f, 1.02f, -0.01f), m),
            dot(float3(-0.02f, -0.02f, 0.99f), m)
        );
    } else {
        float3 gammaSc = float3(1.62f, 1.65f, 1.68f);
        lin = 0.18f * pow(float3(10.0f), -deltaLogE * gammaSc);
        lin = (lin / (1.0f + 0.14f * lin)) * 1.14f;
        float3 m = max(lin, 0.0f);
        lin = float3(
            dot(float3(0.99f, -0.01f, 0.00f), m),
            dot(float3(-0.01f, 1.02f, 0.00f), m),
            dot(float3(-0.01f, -0.01f, 1.05f), m)
        );
    }

    lin = mulMat3(u.calRow0, u.calRow1, u.calRow2, max(lin, 0.0f));
    outSRGB.write(float4(linearToSRGB(clamp(lin, 0.0f, 1.0f)), 1.0f), gid);
}
