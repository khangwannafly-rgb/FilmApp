import CoreGraphics
import Foundation
import simd
import UIKit

// =============================================================================
// Phase 5: On-Device ColorChecker 24-Patch CIEDE2000 Calibrator (SPEC Section 10)
// Pure Swift Sharma/Wu/Dalal (2005) CIEDE2000 + Coordinate-Descent Parameter Fit.
// =============================================================================

public enum ColorScienceMath {
    public static func srgbToLinear(_ s: Double) -> Double {
        let c = max(0.0, min(1.0, s))
        return c <= 0.04045 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
    }

    public static func linearToSRGB(_ l: Double) -> Double {
        let c = max(0.0, min(1.0, l))
        return c <= 0.0031308 ? (c * 12.92) : (1.055 * pow(max(c, 1e-8), 1.0 / 2.4) - 0.055)
    }

    public static func srgbToLab(_ rgb: SIMD3<Double>) -> SIMD3<Double> {
        let r = srgbToLinear(rgb.x)
        let g = srgbToLinear(rgb.y)
        let b = srgbToLinear(rgb.z)
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
        let y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * b) / 1.00000
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883

        func f(_ t: Double) -> Double {
            let eps = 216.0 / 24389.0
            let k = 24389.0 / 27.0
            return t > eps ? cbrt(t) : (k * t + 16.0) / 116.0
        }
        let fx = f(x), fy = f(y), fz = f(z)
        return SIMD3<Double>(116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz))
    }

    public static func ciede2000(_ srgb1: SIMD3<Double>, _ srgb2: SIMD3<Double>) -> Double {
        let lab1 = srgbToLab(srgb1)
        let lab2 = srgbToLab(srgb2)
        let L1 = lab1.x, a1 = lab1.y, b1 = lab1.z
        let L2 = lab2.x, a2 = lab2.y, b2 = lab2.z

        let C1 = hypot(a1, b1)
        let C2 = hypot(a2, b2)
        let Cbar = 0.5 * (C1 + C2)
        let Cbar7 = pow(Cbar, 7.0)
        let G = 0.5 * (1.0 - sqrt(Cbar7 / (Cbar7 + pow(25.0, 7.0))))

        let a1p = (1.0 + G) * a1
        let a2p = (1.0 + G) * a2
        let C1p = hypot(a1p, b1)
        let C2p = hypot(a2p, b2)

        func hueDeg(_ b: Double, _ ap: Double, _ cp: Double) -> Double {
            if cp == 0 { return 0 }
            let deg = atan2(b, ap) * 180.0 / .pi
            return deg >= 0 ? deg : deg + 360.0
        }
        let h1p = hueDeg(b1, a1p, C1p)
        let h2p = hueDeg(b2, a2p, C2p)

        let dLp = L2 - L1
        let dCp = C2p - C1p
        var dhp = 0.0
        if C1p * C2p != 0 {
            let diff = h2p - h1p
            if abs(diff) <= 180.0 { dhp = diff }
            else if diff > 180.0 { dhp = diff - 360.0 }
            else { dhp = diff + 360.0 }
        }
        let dHp = 2.0 * sqrt(C1p * C2p) * sin((dhp * 0.5) * .pi / 180.0)

        let Lbp = 0.5 * (L1 + L2)
        let Cbp = 0.5 * (C1p + C2p)
        var Hbp = h1p + h2p
        if C1p * C2p != 0 {
            if abs(h1p - h2p) <= 180.0 { Hbp = 0.5 * (h1p + h2p) }
            else if h1p + h2p < 360.0 { Hbp = 0.5 * (h1p + h2p + 360.0) }
            else { Hbp = 0.5 * (h1p + h2p - 360.0) }
        }

        let T = 1.0
            - 0.17 * cos((Hbp - 30.0) * .pi / 180.0)
            + 0.24 * cos((2.0 * Hbp) * .pi / 180.0)
            + 0.32 * cos((3.0 * Hbp + 6.0) * .pi / 180.0)
            - 0.20 * cos((4.0 * Hbp - 63.0) * .pi / 180.0)

        let dTheta = 30.0 * exp(-pow((Hbp - 275.0) / 25.0, 2.0))
        let Cbp7 = pow(Cbp, 7.0)
        let RC = 2.0 * sqrt(Cbp7 / (Cbp7 + pow(25.0, 7.0)))
        let L50 = (Lbp - 50.0) * (Lbp - 50.0)
        let SL = 1.0 + (0.015 * L50) / sqrt(20.0 + L50)
        let SC = 1.0 + 0.045 * Cbp
        let SH = 1.0 + 0.015 * Cbp * T
        let RT = -sin((2.0 * dTheta) * .pi / 180.0) * RC

        let tL = dLp / SL
        let tC = dCp / SC
        let tH = dHp / SH
        return sqrt(max(0.0, tL * tL + tC * tC + tH * tH + RT * tC * tH))
    }
}

public enum ColorCheckerCalibrator {
    /// Extracts 24 averaged sRGB patches from a 4x6 grid inside an image (central 80% region).
    public static func sample24Patches(from image: UIImage) -> [SIMD3<Double>]? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width
        let h = cg.height
        guard w >= 24, h >= 16 else { return nil }

        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var patches: [SIMD3<Double>] = []
        let xStart = Double(w) * 0.10, xSpan = Double(w) * 0.80
        let yStart = Double(h) * 0.10, ySpan = Double(h) * 0.80

        for row in 0..<4 {
            for col in 0..<6 {
                let cx = Int(xStart + (Double(col) + 0.5) / 6.0 * xSpan)
                let cy = Int(yStart + (Double(row) + 0.5) / 4.0 * ySpan)
                let rad = max(2, min(w, h) / 60)
                var sr = 0.0, sg = 0.0, sb = 0.0, cnt = 0.0
                for py in max(0, cy - rad)...min(h - 1, cy + rad) {
                    for px in max(0, cx - rad)...min(w - 1, cx + rad) {
                        let off = (py * w + px) * 4
                        sr += Double(rgba[off]) / 255.0
                        sg += Double(rgba[off + 1]) / 255.0
                        sb += Double(rgba[off + 2]) / 255.0
                        cnt += 1.0
                    }
                }
                patches.append(SIMD3<Double>(sr / cnt, sg / cnt, sb / cnt))
            }
        }
        return patches
    }

    /// Fits per-channel exposure bias, contrast, and 3x3 color matrix minimizing mean CIEDE2000 on 24 patches.
    public static func fit(
        filmID: String,
        predictedSRGB: [SIMD3<Double>],
        targetScanSRGB: [SIMD3<Double>]
    ) -> FilmCalibrationOverride {
        let n = min(predictedSRGB.count, targetScanSRGB.count)
        guard n > 0 else { return .identity(for: filmID) }

        func evaluate(_ params: [Double]) -> Double {
            let bias = SIMD3<Double>(params[0], params[1], params[2])
            let contrast = SIMD3<Double>(params[3], params[4], params[5])
            let m01 = params[6], m02 = params[7]
            let m10 = params[8], m12 = params[9]
            let m20 = params[10], m21 = params[11]
            let r0 = SIMD3<Double>(1.0 - m01 - m02, m01, m02)
            let r1 = SIMD3<Double>(m10, 1.0 - m10 - m12, m12)
            let r2 = SIMD3<Double>(m20, m21, 1.0 - m20 - m21)

            var sumDE = 0.0
            for i in 0..<n {
                let p = predictedSRGB[i]
                let lin = SIMD3<Double>(
                    ColorScienceMath.srgbToLinear(p.x),
                    ColorScienceMath.srgbToLinear(p.y),
                    ColorScienceMath.srgbToLinear(p.z)
                )
                let adj = SIMD3<Double>(
                    pow(max(lin.x * pow(2.0, bias.x), 1e-6), contrast.x),
                    pow(max(lin.y * pow(2.0, bias.y), 1e-6), contrast.y),
                    pow(max(lin.z * pow(2.0, bias.z), 1e-6), contrast.z)
                )
                let mixed = SIMD3<Double>(
                    max(0, min(1, simd_dot(r0, adj))),
                    max(0, min(1, simd_dot(r1, adj))),
                    max(0, min(1, simd_dot(r2, adj)))
                )
                let predS = SIMD3<Double>(
                    ColorScienceMath.linearToSRGB(mixed.x),
                    ColorScienceMath.linearToSRGB(mixed.y),
                    ColorScienceMath.linearToSRGB(mixed.z)
                )
                sumDE += ColorScienceMath.ciede2000(predS, targetScanSRGB[i])
            }
            return sumDE / Double(n)
        }

        var params = [0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
        let lower  = [-1.2, -1.2, -1.2, 0.65, 0.65, 0.65, -0.3, -0.3, -0.3, -0.3, -0.3, -0.3]
        let upper  = [ 1.2,  1.2,  1.2, 1.45, 1.45, 1.45,  0.3,  0.3,  0.3,  0.3,  0.3,  0.3]

        let deBefore = evaluate(params)
        var best = deBefore
        var step = 0.08

        for _ in 0..<10 {
            var improved = true
            while improved {
                improved = false
                for k in 0..<params.count {
                    for dir in [-1.0, 1.0] {
                        var cand = params
                        cand[k] = max(lower[k], min(upper[k], params[k] + dir * step))
                        let score = evaluate(cand)
                        if score + 1e-4 < best {
                            best = score
                            params = cand
                            improved = true
                        }
                    }
                }
            }
            step *= 0.5
        }

        let m = [
            [1.0 - params[6] - params[7], params[6], params[7]],
            [params[8], 1.0 - params[8] - params[9], params[9]],
            [params[10], params[11], 1.0 - params[10] - params[11]]
        ]

        return FilmCalibrationOverride(
            filmID: filmID,
            biasEV: Array(params[0...2]),
            contrastScale: Array(params[3...5]),
            colorMatrix: m,
            meanDeltaEBefore: deBefore,
            meanDeltaEAfter: best,
            calibratedAt: Date()
        )
    }
}
