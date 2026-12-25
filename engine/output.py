"""Stage 8: Optical paper printing (RA-4 / B&W grades), dual scanner profiles (warm/cool), slide projection, and negative strips."""

from __future__ import annotations

import numpy as np

from .film_stock import FilmStock


def linear_to_srgb(linear: np.ndarray) -> np.ndarray:
    x = np.clip(linear.astype(np.float32), 0.0, 1.0)
    return np.where(x <= 0.0031308, x * 12.92, 1.055 * np.power(np.maximum(x, 1e-8), 1.0 / 2.4) - 0.055).astype(np.float32)


def render_negative_strip_srgb(density_rgb: np.ndarray, stock: FilmStock) -> np.ndarray:
    """Visualizes the developed film strip on a backlit light table (uninverted orange-masked C-41 or silver B&W)."""
    if stock.is_slide:
        return render_output_srgb(density_rgb, stock, output_mode="slide")
    # Optical transmittance T = 10^(-D) directly displays the orange mask (B>G>R Dmin -> low blue, high red transmittance!)
    trans = np.power(10.0, -np.clip(density_rgb.astype(np.float32), 0.0, 4.0))
    # Light table viewing exposure lift (~1.8x)
    return linear_to_srgb(np.clip(trans * 1.8, 0.0, 1.0))


def _reference_midgray_density(stock: FilmStock, process_mode: str) -> np.ndarray:
    ref_logH = np.full((1, 1, 3), stock.logH_ref, dtype=np.float32)
    return stock.evaluate_characteristic_curve(ref_logH, process_mode="normal")[0, 0]


def render_output_srgb(
    density_rgb: np.ndarray,
    stock: FilmStock,
    output_mode: str = "print",
    bw_contrast_grade: float = 2.5,
    print_exposure_bias: float = 0.0,
    process_mode: str = "normal",
    calibration_bias_ev: np.ndarray | None = None,
    calibration_contrast: np.ndarray | None = None,
    calibration_matrix: np.ndarray | None = None,
) -> np.ndarray:
    """Stage 8: Converts developed film density -> display sRGB (0..1).

    Modes:
    - "print": Optical RA-4 paper (C-41) or Variable-Contrast Silver Gelatin paper (B&W).
    - "scan_warm": Warm film scanner profile (Frontier-inspired warm highlights, lush mids).
    - "scan_cool": Cool film scanner profile (Noritsu-inspired crisp neutral-cool balance).
    - Slide (E-6) ALWAYS bypasses printing step per SPEC Section 7!
    """
    d = density_rgb.astype(np.float32)

    # ===== E-6 & K-14 SLIDE (POSITIVE REVERSAL — BYPASSES PRINTING) =====
    if stock.is_slide:
        dmin = stock.dmin_rgb()
        # Positive transparency on light box: T = 10^(-(D - Dmin))
        d_eff = np.maximum(d - dmin[None, None, :], np.float32(0.0))
        if stock.is_k14:
            # Convert Status A readings to Equivalent Neutral Density (E.N.D.) per Kodak E-88 (Visual Neutral @ D=1.0)
            d_mid = _reference_midgray_density(stock, "normal")
            end_scale = np.maximum(d_mid[1] - dmin[1], np.float32(0.05)) / np.maximum(d_mid - dmin, np.float32(0.05))
            d_eff = d_eff * end_scale[None, None, :]
        if calibration_contrast is not None:
            d_eff = d_eff * calibration_contrast.astype(np.float32)[None, None, :]
        # K-14 Kodachrome uses higher dye projection contrast (0.96) vs E-6 (0.90)
        proj_gamma = np.float32(0.96 if stock.is_k14 else 0.90)
        lin = np.power(10.0, -d_eff * proj_gamma)
        if stock.is_k14:
            k14_mat = np.array([
                [1.04, -0.02, -0.01],
                [-0.01, 1.02, -0.01],
                [-0.01, -0.02, 1.03],
            ], dtype=np.float32)
            lin = np.einsum("...j,ij->...i", np.maximum(lin, 0.0), k14_mat)
        if output_mode == "scan_warm":
            lin = lin * np.array([1.03, 1.00, 0.96], dtype=np.float32)[None, None, :]
        elif output_mode == "scan_cool":
            lin = lin * np.array([0.97, 1.00, 1.04], dtype=np.float32)[None, None, :]
        if calibration_matrix is not None:
            lin = np.einsum("...j,ij->...i", lin, calibration_matrix.astype(np.float32))
        return linear_to_srgb(np.clip(lin, 0.0, 1.0))

    # ===== B&W NEGATIVE =====
    if stock.is_bw:
        d_mid = _reference_midgray_density(stock, process_mode)[0]
        # Paper log exposure from negative transmittance: higher negative density -> less paper exposure -> brighter print!
        delta_logE_paper = -(d[..., 0] - d_mid) + np.float32(print_exposure_bias * 0.30103)

        # Variable-contrast B&W paper grade (0.0 = soft gamma ~1.1, 2.5 = normal ~2.1, 5.0 = hard ~3.4)
        grade = float(np.clip(bw_contrast_grade, 0.0, 5.0))
        paper_gamma = 1.15 + 0.44 * grade
        # Logistic paper density curve (Dmin=0.05 paper base white, Dmax=2.15 deep silver black)
        d_paper_min = 0.05
        d_paper_max = 2.15
        # Anchor mid-gray (delta_logE_paper = 0) at reflectance 0.18 -> D_paper = -log10(0.18) = 0.745
        p_mid = (0.745 - d_paper_min) / (d_paper_max - d_paper_min)
        logit_mid = float(np.log(p_mid / (1.0 - p_mid)))
        z = logit_mid + (4.0 * paper_gamma / (d_paper_max - d_paper_min)) * delta_logE_paper
        d_paper = d_paper_min + (d_paper_max - d_paper_min) / (1.0 + np.exp(-np.clip(z, -20.0, 20.0)))
        lin_gray = np.power(10.0, -d_paper).astype(np.float32)
        # Normalize paper white (Dmin=0.05) cleanly
        lin_gray = np.clip((lin_gray - 10.0 ** (-d_paper_max)) / (10.0 ** (-d_paper_min) - 10.0 ** (-d_paper_max)), 0.0, 1.0)

        if output_mode == "scan_warm":
            tint = np.array([1.02, 1.00, 0.95], dtype=np.float32)
        elif output_mode == "scan_cool":
            tint = np.array([0.97, 0.99, 1.03], dtype=np.float32)
        else:
            tint = np.array([1.0, 1.0, 1.0], dtype=np.float32)
        lin_rgb = lin_gray[:, :, None] * tint[None, None, :]
        return linear_to_srgb(lin_rgb)

    # ===== C-41 & ECN-2 COLOR NEGATIVE (OPTICAL RA-4 / 2383 CINEMA PRINT OR DUAL SCANNER) =====
    d_mid = _reference_midgray_density(stock, process_mode)

    # Enlarger neutral filtration / scanner auto-mask cancellation at mid-gray reference density
    # (Physically removes the orange mask without fake LUTs!)
    delta_d = d - d_mid[None, None, :]
    if calibration_bias_ev is not None:
        delta_d = delta_d + (calibration_bias_ev.astype(np.float32) * np.float32(0.30103 * 0.62))[None, None, :]
    if calibration_contrast is not None:
        delta_d = delta_d * calibration_contrast.astype(np.float32)[None, None, :]

    delta_logE = -delta_d + np.float32(print_exposure_bias * 0.30103)

    if stock.is_ecn2:
        # ECN-2 cinema negative has lower native gamma (~0.52) designed for higher-gamma 2383 cinema print / DI scan
        if output_mode == "print":
            d_min_p = 0.05
            d_max_p = 2.45
            paper_gamma = np.array([2.65, 2.70, 2.78], dtype=np.float32)
            p_mid = (0.745 - d_min_p) / (d_max_p - d_min_p)
            logit_mid = float(np.log(p_mid / (1.0 - p_mid)))
            z = logit_mid + (4.0 * paper_gamma[None, None, :] / (d_max_p - d_min_p)) * delta_logE
            d_paper = d_min_p + (d_max_p - d_min_p) / (1.0 + np.exp(-np.clip(z, -20.0, 20.0)))
            lin = np.power(10.0, -d_paper).astype(np.float32)
            lin = (lin - 10.0 ** (-d_max_p)) / (10.0 ** (-d_min_p) - 10.0 ** (-d_max_p))
            dye_mat = np.array([
                [1.05, -0.03, -0.02],
                [-0.02, 1.03, -0.01],
                [-0.01, -0.02, 1.04],
            ], dtype=np.float32)
            lin = np.einsum("...j,ij->...i", np.clip(lin, 0.0, 1.0), dye_mat)
        elif output_mode == "scan_warm":
            gamma_sc = np.array([1.96, 2.00, 2.08], dtype=np.float32)
            lin = 0.18 * np.power(10.0, -delta_logE * gamma_sc[None, None, :])
            lin = lin / (1.0 + 0.16 * lin) * 1.16
            warm_mat = np.array([
                [1.05, -0.02, -0.02],
                [-0.01, 1.02, -0.01],
                [-0.02, -0.01, 0.99],
            ], dtype=np.float32)
            lin = np.einsum("...j,ij->...i", np.maximum(lin, 0.0), warm_mat)
        else:
            gamma_sc = np.array([1.86, 1.90, 1.94], dtype=np.float32)
            lin = 0.18 * np.power(10.0, -delta_logE * gamma_sc[None, None, :])
            lin = lin / (1.0 + 0.13 * lin) * 1.13
            cool_mat = np.array([
                [0.99, -0.01, 0.00],
                [-0.01, 1.02, 0.00],
                [-0.01, -0.01, 1.04],
            ], dtype=np.float32)
            lin = np.einsum("...j,ij->...i", np.maximum(lin, 0.0), cool_mat)
    elif output_mode == "print":
        # Physical RA-4 Color Paper characteristic S-curve (Kodak Endura Premier style)
        d_min_p = 0.06
        d_max_p = 2.25
        paper_gamma = np.array([2.25, 2.30, 2.38], dtype=np.float32)
        p_mid = (0.745 - d_min_p) / (d_max_p - d_min_p)
        logit_mid = float(np.log(p_mid / (1.0 - p_mid)))
        z = logit_mid + (4.0 * paper_gamma[None, None, :] / (d_max_p - d_min_p)) * delta_logE
        d_paper = d_min_p + (d_max_p - d_min_p) / (1.0 + np.exp(-np.clip(z, -20.0, 20.0)))
        lin = np.power(10.0, -d_paper).astype(np.float32)
        lin = (lin - 10.0 ** (-d_max_p)) / (10.0 ** (-d_min_p) - 10.0 ** (-d_max_p))
        # Optical dye spectral cross-talk matrix of RA-4 print dyes
        dye_mat = np.array([
            [1.04, -0.03, -0.01],
            [-0.02, 1.04, -0.02],
            [-0.01, -0.03, 1.04],
        ], dtype=np.float32)
        lin = np.einsum("...j,ij->...i", np.clip(lin, 0.0, 1.0), dye_mat)
    elif output_mode == "scan_warm":
        # Warm scanner profile (Frontier-style: warmer skin/golden highlights, punchy mids)
        gamma_sc = np.array([1.72, 1.76, 1.84], dtype=np.float32)
        lin = 0.18 * np.power(10.0, -delta_logE * gamma_sc[None, None, :])
        # Smooth scanner highlight roll-off (Reinhard-like physical shoulder)
        lin = lin / (1.0 + 0.18 * lin) * 1.18
        warm_mat = np.array([
            [1.06, -0.02, -0.02],
            [-0.01, 1.02, -0.01],
            [-0.02, -0.02, 0.99],
        ], dtype=np.float32)
        lin = np.einsum("...j,ij->...i", np.maximum(lin, 0.0), warm_mat)
    elif output_mode == "scan_cool":
        # Cool scanner profile (Noritsu-style: wide dynamic range, crisp neutral-cool shadows)
        gamma_sc = np.array([1.62, 1.65, 1.68], dtype=np.float32)
        lin = 0.18 * np.power(10.0, -delta_logE * gamma_sc[None, None, :])
        lin = lin / (1.0 + 0.14 * lin) * 1.14
        cool_mat = np.array([
            [0.99, -0.01, 0.00],
            [-0.01, 1.02, 0.00],
            [-0.01, -0.01, 1.05],
        ], dtype=np.float32)
        lin = np.einsum("...j,ij->...i", np.maximum(lin, 0.0), cool_mat)
    else:
        raise ValueError(f"Unknown output_mode: {output_mode}")

    if calibration_matrix is not None:
        lin = np.einsum("...j,ij->...i", np.maximum(lin, 0.0), calibration_matrix.astype(np.float32))

    return linear_to_srgb(np.clip(lin, 0.0, 1.0))
