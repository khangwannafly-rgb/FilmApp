"""Stage 6a: Spectral upsampling, film spectral sensitivity integration, CIEDE2000, and ColorChecker calibration."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Callable

import numpy as np
from scipy.optimize import least_squares

from .film_stock import FilmStock
from .filters import OpticalFilter

WL_GRID = np.arange(380.0, 710.0, 10.0, dtype=np.float64)  # 33 wavelengths: 380..700nm


def planck_illuminant_spectrum(kelvin: float, wl_nm: np.ndarray = WL_GRID) -> np.ndarray:
    """Normalized blackbody/daylight spectral power distribution over wl_nm (normalized to 1.0 at 560nm)."""
    h = 6.62607015e-34
    c = 2.99792458e8
    k = 1.380649e-23
    wl_m = wl_nm * 1e-9
    c1 = 2.0 * h * c * c
    c2 = h * c / k
    spd = c1 / (np.power(wl_m, 5.0) * (np.exp(c2 / (wl_m * kelvin)) - 1.0))
    ref_560 = float(np.interp(560.0, wl_nm, spd))
    return (spd / max(ref_560, 1e-12)).astype(np.float64)


def srgb_spectral_basis(wl_nm: np.ndarray = WL_GRID) -> np.ndarray:
    """Smooth physical partition-of-unity reflectance basis [3, N_wl] for linear sRGB -> spectrum.

    Guarantees:
    - Non-negative everywhere.
    - b_R(wl) + b_G(wl) + b_B(wl) == 1.0 at every wavelength (so neutral gray [g, g, g] maps to flat spectrum g).
    """
    b_raw = np.exp(-0.5 * ((wl_nm - 450.0) / 42.0) ** 2)
    g_raw = np.exp(-0.5 * ((wl_nm - 540.0) / 46.0) ** 2)
    r_raw = np.exp(-0.5 * ((wl_nm - 625.0) / 52.0) ** 2) + 0.08 * np.exp(-0.5 * ((wl_nm - 430.0) / 35.0) ** 2)
    raw = np.stack([r_raw, g_raw, b_raw], axis=0)
    total = np.maximum(np.sum(raw, axis=0, keepdims=True), 1e-12)
    return raw / total


def compute_film_spectral_exposure_matrix(
    stock: FilmStock,
    optical_filter: OpticalFilter | None = None,
    compensate_scalar_factor: bool = False,
) -> np.ndarray:
    """Computes exact 3x3 matrix mapping linear scene sRGB -> film layer relative exposures (18% gray -> 1.0).

    Integrates smooth RGB spectral basis * calibration illuminant * optional physical optical filter T(lambda)
    * datasheet spectral sensitivity S_c(lambda), normalized against unfiltered sensitivity Z_c so color filters
    and ND filters preserve exact physical spectral attenuation and conversion.
    """
    ss = stock.data["spectral_sensitivity"]
    wl = np.asarray(ss["wavelengths_nm"], dtype=np.float64)
    basis = srgb_spectral_basis(wl)  # (3, N)
    illuminant = planck_illuminant_spectrum(stock.color_balance_kelvin, wl)  # (N,)
    trans = optical_filter.transmittance_on_grid(wl) if optical_filter is not None else np.ones_like(wl)
    factor_comp = (2.0 ** optical_filter.filter_factor_stops) if (optical_filter is not None and compensate_scalar_factor) else 1.0

    if stock.is_bw:
        s_pan = np.power(10.0, np.asarray(ss["log_s_pan"], dtype=np.float64))
        z0 = float(np.sum(s_pan * illuminant))
        weights = (basis * (illuminant * trans)[None, :]) @ s_pan  # (3,)
        row = (weights / max(z0, 1e-12)) * factor_comp
        return np.stack([row, row, row], axis=0).astype(np.float32)

    s_red = np.power(10.0, np.asarray(ss["log_s_red"], dtype=np.float64))
    s_green = np.power(10.0, np.asarray(ss["log_s_green"], dtype=np.float64))
    s_blue = np.power(10.0, np.asarray(ss["log_s_blue"], dtype=np.float64))
    sens = np.stack([s_red, s_green, s_blue], axis=0)  # (3, N)

    # Unfiltered normalization Z_c so [1, 1, 1] without filter -> exposure 1.0
    z0 = np.maximum(np.sum(sens * illuminant[None, :], axis=1, keepdims=True), 1e-12)
    # Filtered integral: M[layer, primary] = sum_wl sens[layer, wl] * T(wl) * illuminant[wl] * basis[primary, wl]
    mat = (sens * (illuminant * trans)[None, :]) @ basis.T  # (3, 3)
    mat = (mat / z0) * factor_comp
    return mat.astype(np.float32)


def linear_rgb_to_emulsion_logH(
    linear_exposed_rgb: np.ndarray,
    stock: FilmStock,
    optical_filter: OpticalFilter | None = None,
    compensate_scalar_factor: bool = False,
) -> np.ndarray:
    """Stage 6a: Spectral upsampling & emulsion layer integration -> physical log10(H) in lux-seconds.

    Calibrated so a 18% reflectance neutral gray card (0.18, 0.18, 0.18) at delta_stop = 0
    lands at the film's exact datasheet logH_ref!
    """
    mat = compute_film_spectral_exposure_matrix(
        stock,
        optical_filter=optical_filter,
        compensate_scalar_factor=compensate_scalar_factor,
    )
    rel_exp = np.einsum("...j,ij->...i", linear_exposed_rgb.astype(np.float32), mat)
    # 0.18 neutral reflectance -> relative exposure 1.0 -> log10(H) == stock.logH_ref
    h_ref = float(10.0 ** stock.logH_ref)
    h_lux_s = np.maximum(rel_exp / np.float32(0.18), np.float32(1e-7)) * np.float32(h_ref)
    return np.log10(h_lux_s).astype(np.float32)


# MARK: - CIE Lab & Exact CIEDE2000 (Sharma, Wu & Dalal 2005) for ColorChecker Calibration (SPEC Section 10)

_SRGB_TO_XYZ_D65 = np.array([
    [0.4124564, 0.3575761, 0.1804375],
    [0.2126729, 0.7151522, 0.0721750],
    [0.0193339, 0.1191920, 0.9503041],
], dtype=np.float64)
_D65_WHITE = np.array([0.95047, 1.00000, 1.08883], dtype=np.float64)


def srgb_to_linear(srgb: np.ndarray) -> np.ndarray:
    s = np.clip(srgb.astype(np.float64), 0.0, 1.0)
    return np.where(s <= 0.04045, s / 12.92, np.power((s + 0.055) / 1.055, 2.4))


def srgb_to_lab(srgb: np.ndarray) -> np.ndarray:
    lin = srgb_to_linear(srgb)
    xyz = np.einsum("...j,ij->...i", lin, _SRGB_TO_XYZ_D65)
    xyz_n = xyz / _D65_WHITE
    eps = 216.0 / 24389.0
    kappa = 24389.0 / 27.0
    f = np.where(xyz_n > eps, np.cbrt(xyz_n), (kappa * xyz_n + 16.0) / 116.0)
    L = 116.0 * f[..., 1] - 16.0
    a = 500.0 * (f[..., 0] - f[..., 1])
    b = 200.0 * (f[..., 1] - f[..., 2])
    return np.stack([L, a, b], axis=-1)


def delta_e_2000(srgb1: np.ndarray, srgb2: np.ndarray) -> np.ndarray:
    """Exact CIEDE2000 color difference between two sRGB arrays (0..1)."""
    lab1 = srgb_to_lab(srgb1)
    lab2 = srgb_to_lab(srgb2)
    L1, a1, b1 = lab1[..., 0], lab1[..., 1], lab1[..., 2]
    L2, a2, b2 = lab2[..., 0], lab2[..., 1], lab2[..., 2]

    C1 = np.sqrt(a1 * a1 + b1 * b1)
    C2 = np.sqrt(a2 * a2 + b2 * b2)
    C_bar = 0.5 * (C1 + C2)
    C_bar7 = np.power(C_bar, 7.0)
    G = 0.5 * (1.0 - np.sqrt(C_bar7 / (C_bar7 + 25.0**7)))

    a1p = (1.0 + G) * a1
    a2p = (1.0 + G) * a2
    C1p = np.sqrt(a1p * a1p + b1 * b1)
    C2p = np.sqrt(a2p * a2p + b2 * b2)

    h1p = np.degrees(np.arctan2(b1, a1p)) % 360.0
    h2p = np.degrees(np.arctan2(b2, a2p)) % 360.0
    h1p = np.where((C1p == 0.0), 0.0, h1p)
    h2p = np.where((C2p == 0.0), 0.0, h2p)

    dLp = L2 - L1
    dCp = C2p - C1p

    dhp_raw = h2p - h1p
    dhp = np.where(
        (C1p * C2p) == 0.0,
        0.0,
        np.where(
            np.abs(dhp_raw) <= 180.0,
            dhp_raw,
            np.where(dhp_raw > 180.0, dhp_raw - 360.0, dhp_raw + 360.0),
        ),
    )
    dHp = 2.0 * np.sqrt(C1p * C2p) * np.sin(np.radians(0.5 * dhp))

    Lbp = 0.5 * (L1 + L2)
    Cbp = 0.5 * (C1p + C2p)

    h_sum = h1p + h2p
    Hbp = np.where(
        (C1p * C2p) == 0.0,
        h_sum,
        np.where(
            np.abs(h1p - h2p) <= 180.0,
            0.5 * h_sum,
            np.where(h_sum < 360.0, 0.5 * (h_sum + 360.0), 0.5 * (h_sum - 360.0)),
        ),
    )

    T = (
        1.0
        - 0.17 * np.cos(np.radians(Hbp - 30.0))
        + 0.24 * np.cos(np.radians(2.0 * Hbp))
        + 0.32 * np.cos(np.radians(3.0 * Hbp + 6.0))
        - 0.20 * np.cos(np.radians(4.0 * Hbp - 63.0))
    )
    d_theta = 30.0 * np.exp(-(((Hbp - 275.0) / 25.0) ** 2))
    Cbp7 = np.power(Cbp, 7.0)
    RC = 2.0 * np.sqrt(Cbp7 / (Cbp7 + 25.0**7))
    Lbp_50_sq = (Lbp - 50.0) ** 2
    SL = 1.0 + (0.015 * Lbp_50_sq) / np.sqrt(20.0 + Lbp_50_sq)
    SC = 1.0 + 0.045 * Cbp
    SH = 1.0 + 0.015 * Cbp * T
    RT = -np.sin(np.radians(2.0 * d_theta)) * RC

    term_L = dLp / SL
    term_C = dCp / SC
    term_H = dHp / SH
    dE = np.sqrt(term_L**2 + term_C**2 + term_H**2 + RT * term_C * term_H)
    return dE


@dataclass
class CalibrationResult:
    mean_de2000_before: float
    max_de2000_before: float
    mean_de2000_after: float
    max_de2000_after: float
    channel_exposure_bias_ev: list[float]
    channel_contrast_scale: list[float]
    color_correction_matrix: list[list[float]]


def fit_colorchecker_calibration(
    raw_patches_linear: np.ndarray,
    target_film_scan_srgb: np.ndarray,
    render_fn: Callable[[np.ndarray, np.ndarray, np.ndarray, np.ndarray], np.ndarray],
) -> CalibrationResult:
    """Fits per-channel exposure bias (3), contrast scale (3), and 3x3 color matrix (6 off-diagonals)
    to minimize CIEDE2000 on 24 ColorChecker patches (SPEC Section 10).
    """
    raw_p = raw_patches_linear.reshape(-1, 3).astype(np.float32)
    tgt_p = target_film_scan_srgb.reshape(-1, 3).astype(np.float32)

    init_bias = np.zeros(3, dtype=np.float64)
    init_contrast = np.ones(3, dtype=np.float64)
    init_mat = np.eye(3, dtype=np.float64)

    pred_before = render_fn(raw_p, init_bias, init_contrast, init_mat)
    de_before = delta_e_2000(pred_before, tgt_p)

    # 12 free parameters: 3 EV bias + 3 contrast scale + 6 off-diagonal matrix entries
    x0 = np.array([0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0], dtype=np.float64)
    lb = np.array([-1.5, -1.5, -1.5, 0.6, 0.6, 0.6, -0.35, -0.35, -0.35, -0.35, -0.35, -0.35])
    ub = np.array([1.5, 1.5, 1.5, 1.5, 1.5, 1.5, 0.35, 0.35, 0.35, 0.35, 0.35, 0.35])

    def unpack(x: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        bias = x[0:3]
        contrast = x[3:6]
        m = np.array([
            [1.0 - x[6] - x[7], x[6], x[7]],
            [x[8], 1.0 - x[8] - x[9], x[9]],
            [x[10], x[11], 1.0 - x[10] - x[11]],
        ], dtype=np.float64)
        return bias, contrast, m

    def residuals(x: np.ndarray) -> np.ndarray:
        bias, contrast, m = unpack(x)
        pred = render_fn(raw_p, bias, contrast, m)
        lab_pred = srgb_to_lab(pred)
        lab_tgt = srgb_to_lab(tgt_p)
        return (lab_pred - lab_tgt).ravel()

    res = least_squares(residuals, x0, bounds=(lb, ub), diff_step=1e-4, max_nfev=250)
    bias_opt, contrast_opt, mat_opt = unpack(res.x)
    pred_after = render_fn(raw_p, bias_opt, contrast_opt, mat_opt)
    de_after = delta_e_2000(pred_after, tgt_p)

    return CalibrationResult(
        mean_de2000_before=float(np.mean(de_before)),
        max_de2000_before=float(np.max(de_before)),
        mean_de2000_after=float(np.mean(de_after)),
        max_de2000_after=float(np.max(de_after)),
        channel_exposure_bias_ev=[round(float(v), 5) for v in bias_opt],
        channel_contrast_scale=[round(float(v), 5) for v in contrast_opt],
        color_correction_matrix=[[round(float(v), 5) for v in row] for row in mat_opt],
    )
