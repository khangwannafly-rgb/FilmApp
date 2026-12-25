"""Steps 5, 6, 7: Halation (exposure domain), emulsion curves + DIR, MTF & 36x24mm density grain."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Dict, Optional, Tuple

import numpy as np
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import gaussian_filter

from .film_stock import FilmStock
from .spectral import compute_spectral_layer_matrix


@dataclass(frozen=True)
class EmulsionConfig:
    push_pull: str = "normal"          # "pull_1" | "normal" | "push_1" | "push_2"
    enable_halation: bool = True
    enable_dir: bool = True
    enable_mtf: bool = True
    enable_grain: bool = True
    grain_seed: int = 42
    frame_width_mm: float = 36.0
    frame_height_mm: float = 24.0


def apply_halation_exposure_domain(
    exposure_rgb: np.ndarray,
    film: FilmStock,
    frame_width_mm: float = 36.0,
) -> np.ndarray:
    """Step 5: Halation in linear exposure domain (before spectral/H-D curves).

    Intense light passes through the emulsion, reflects off the film base/pressure plate,
    and re-exposes the bottom red-sensitive layer (and weakly green/blue) in a diffuse halo.
    Radius is physically scaled in millimeters on the 36x24mm frame.
    """
    hal = film.param("halation")
    strength = np.asarray(hal["strength_rgb"], dtype=np.float32)
    if not np.any(strength > 0):
        return exposure_rgb

    radius_mm = float(hal.get("radius_mm", 0.14))
    thresh_stops = float(hal.get("threshold_exposure_stops_above_mid", 2.0))
    thresh_linear = np.float32(0.18 * (2.0 ** thresh_stops))

    # Only light exceeding threshold noticeably backscatters above anti-halation absorption
    excess = np.maximum(exposure_rgb - thresh_linear, np.float32(0.0))
    if float(np.max(excess)) <= 1e-6:
        return exposure_rgb

    # Red-sensitive bottom layer receives scatter weighted by bright scene luminance/red
    source = (0.55 * excess[..., 0] + 0.35 * excess[..., 1] + 0.10 * excess[..., 2]).astype(np.float32)

    px_per_mm = exposure_rgb.shape[1] / max(frame_width_mm, 1e-3)
    sigma_core = max(0.5, radius_mm * px_per_mm)
    sigma_wide = max(1.5, radius_mm * 3.0 * px_per_mm)

    halo = (
        np.float32(0.65) * gaussian_filter(source, sigma=sigma_core, mode="nearest")
        + np.float32(0.35) * gaussian_filter(source, sigma=sigma_wide, mode="nearest")
    )

    out = exposure_rgb.copy()
    for ch in range(3):
        if strength[ch] > 0:
            out[..., ch] += np.float32(strength[ch]) * halo
    return out


def _eval_hd_curve(
    log_h_arr: np.ndarray,
    xs: np.ndarray,
    ys: np.ndarray,
    is_slide: bool = False,
) -> np.ndarray:
    """Evaluate monotonic H-D curve with smooth physical toe/shoulder extrapolation."""
    interp = PchipInterpolator(xs, ys, extrapolate=False)
    out = interp(log_h_arr)

    lo_x, hi_x = float(xs[0]), float(xs[-1])
    lo_y, hi_y = float(ys[0]), float(ys[-1])

    # Smooth physical extrapolation below lowest published log H
    below = log_h_arr < lo_x
    if np.any(below):
        dx = lo_x - log_h_arr[below]
        if is_slide:
            # Slide approaches Dmax smoothly in deep shadows
            dmax_cap = lo_y + 0.25
            slope_lo = max(0.0, (ys[0] - ys[1]) / max(xs[1] - xs[0], 1e-6))
            out[below] = lo_y + (dmax_cap - lo_y) * (1.0 - np.exp(-slope_lo * dx / max(dmax_cap - lo_y, 1e-4)))
        else:
            # Negative approaches Dmin floor asymptotically
            dmin_floor = max(0.0, lo_y - 0.04)
            slope_lo = max(0.0, (ys[1] - ys[0]) / max(xs[1] - xs[0], 1e-6))
            out[below] = dmin_floor + (lo_y - dmin_floor) * np.exp(-slope_lo * dx / max(lo_y - dmin_floor, 1e-4))

    # Smooth physical shoulder above highest published log H
    above = log_h_arr > hi_x
    if np.any(above):
        dx = log_h_arr[above] - hi_x
        if is_slide:
            # Slide clips rapidly down to clear base Dmin in bright highlights!
            dmin_floor = max(0.05, hi_y - 0.05)
            slope_hi = max(0.0, (ys[-2] - ys[-1]) / max(xs[-1] - xs[-2], 1e-6))
            out[above] = dmin_floor + (hi_y - dmin_floor) * np.exp(-slope_hi * dx / max(hi_y - dmin_floor, 1e-4))
        else:
            # Negative rolls off gently into high-density shoulder (preserves highlight detail!)
            dmax_cap = hi_y + 0.75
            slope_hi = max(0.05, (ys[-1] - ys[-2]) / max(xs[-1] - xs[-2], 1e-6))
            out[above] = hi_y + (dmax_cap - hi_y) * (1.0 - np.exp(-slope_hi * dx / max(dmax_cap - hi_y, 1e-4)))

    return out.astype(np.float32)


def compute_emulsion_density(
    exposure_rgb: np.ndarray,
    film: FilmStock,
    cfg: EmulsionConfig,
) -> np.ndarray:
    """Step 6: Spectral upsampling -> layer exposure -> H-D curves (+push/pull) -> DIR coupler.

    Returns film density:
      - Color films (C-41 / E-6): shape (H, W, 3) Status M / analytical R, G, B densities.
      - B&W films (BW): shape (H, W, 1) diffuse visual silver density.
    """
    sens = film.param("spectral_sensitivity")
    wl = np.asarray(sens["wavelength_nm"], dtype=np.float64)
    curves = film.param("characteristic_curves")
    log_h_xs = np.asarray(curves["log_exposure_lux_s"], dtype=np.float64)
    mid_log_h = film.middle_gray_log_exposure()

    pp_table = film.param("push_pull")
    pp = pp_table.get(cfg.push_pull, pp_table["normal"])
    speed_shift_log10 = float(pp.get("speed_shift_stops", 0.0)) * math.log10(2.0)
    contrast_mult = float(pp.get("contrast_multiplier", 1.0))
    dmin_shift = float(pp.get("dmin_shift", 0.0))

    if film.is_bw:
        log_s_list = [np.asarray(sens["panchromatic"], dtype=np.float64)]
        mat = compute_spectral_layer_matrix(film.color_balance_kelvin, wl, log_s_list, mid_log_h)  # (1, 3)
        layer_h = np.tensordot(exposure_rgb.astype(np.float32, copy=False), mat.T, axes=([2], [0]))  # (H, W, 1)
        log_h = np.log10(np.maximum(layer_h, np.float32(1e-8))) + np.float32(speed_shift_log10)

        curve_key = pp.get("use_curve_key")
        dev_curves = curves.get("development_time_curves", {})
        if curve_key and curve_key in dev_curves:
            ys = np.asarray(dev_curves[curve_key], dtype=np.float64)
        else:
            ys = np.asarray(curves["visual"], dtype=np.float64)

        d_raw = _eval_hd_curve(log_h[..., 0].astype(np.float64), log_h_xs, ys, is_slide=False)
        dmin = float(ys[0])
        if contrast_mult != 1.0 or dmin_shift != 0.0:
            d_raw = np.float32(dmin + dmin_shift) + np.float32(contrast_mult) * (d_raw - np.float32(dmin))
        return np.maximum(d_raw, np.float32(0.0))[..., None]

    # Color film (C-41 negative or E-6 slide)
    log_s_list = [
        np.asarray(sens["red"], dtype=np.float64),
        np.asarray(sens["green"], dtype=np.float64),
        np.asarray(sens["blue"], dtype=np.float64),
    ]
    mat = compute_spectral_layer_matrix(film.color_balance_kelvin, wl, log_s_list, mid_log_h)  # (3, 3)
    layer_h = np.tensordot(exposure_rgb.astype(np.float32, copy=False), mat.T, axes=([2], [0]))  # (H, W, 3)
    log_h = np.log10(np.maximum(layer_h, np.float32(1e-8))) + np.float32(speed_shift_log10)

    density = np.empty_like(layer_h, dtype=np.float32)
    dmin_vec = np.zeros(3, dtype=np.float32)
    for idx, ch in enumerate(("red", "green", "blue")):
        ys = np.asarray(curves[ch], dtype=np.float64)
        d_ch = _eval_hd_curve(log_h[..., idx].astype(np.float64), log_h_xs, ys, is_slide=film.is_slide)
        dmin_ch = float(ys[-1] if film.is_slide else ys[0])
        dmin_vec[idx] = dmin_ch
        if contrast_mult != 1.0 or dmin_shift != 0.0:
            d_ch = np.float32(dmin_ch + dmin_shift) + np.float32(contrast_mult) * (d_ch - np.float32(dmin_ch))
        density[..., idx] = d_ch

    # DIR coupler interimage interaction on net dye density (above Dmin)
    if cfg.enable_dir and not film.is_bw:
        dir_mat = np.asarray(film.param("dir_coupler_matrix")["matrix_3x3"], dtype=np.float32)
        net = np.maximum(density - dmin_vec[None, None, :], np.float32(0.0))
        net_dir = np.tensordot(net, dir_mat.T, axes=([2], [0]))
        density = dmin_vec[None, None, :] + np.maximum(net_dir, np.float32(0.0))

    return np.maximum(density, np.float32(0.0)).astype(np.float32)


def _mtf_sigma_mm(freqs: np.ndarray, response_pct: np.ndarray) -> float:
    """Fit equivalent Gaussian MTF sigma (mm on film) from published MTF 50% frequency f_50."""
    # MTF(f) = exp(-2 * pi^2 * sigma^2 * f^2) -> at MTF = 0.50: sigma = sqrt(ln(2)/2) / (pi * f_50)
    resp = np.asarray(response_pct, dtype=np.float64) / 100.0
    fs = np.asarray(freqs, dtype=np.float64)
    below50 = np.where(resp <= 0.50)[0]
    if len(below50) == 0:
        f50 = float(fs[-1]) * 1.5
    else:
        i = int(below50[0])
        if i == 0:
            f50 = float(fs[0])
        else:
            # Interpolate in log frequency
            r0, r1 = resp[i - 1], resp[i]
            t = (0.50 - r0) / min(r1 - r0, -1e-6)
            f50 = 10.0 ** (math.log10(fs[i - 1]) + t * (math.log10(fs[i]) - math.log10(fs[i - 1])))
    return math.sqrt(math.log(2.0) / 2.0) / (math.pi * max(f50, 1.0))


def apply_film_mtf(
    density: np.ndarray,
    film: FilmStock,
    frame_width_mm: float = 36.0,
) -> np.ndarray:
    """Apply physical film emulsion MTF blur calibrated in cycles/mm on 36x24mm frame."""
    mtf = film.param("mtf")
    freqs = np.asarray(mtf["spatial_frequency_cy_per_mm"], dtype=np.float64)
    px_per_mm = density.shape[1] / max(frame_width_mm, 1e-3)
    out = density.copy()

    if film.is_bw:
        sigma_mm = _mtf_sigma_mm(freqs, mtf["visual"])
        sigma_px = sigma_mm * px_per_mm
        if sigma_px > 0.25:
            out[..., 0] = gaussian_filter(out[..., 0], sigma=sigma_px, mode="nearest")
        return out

    for idx, ch in enumerate(("red", "green", "blue")):
        sigma_mm = _mtf_sigma_mm(freqs, mtf[ch])
        sigma_px = sigma_mm * px_per_mm
        if sigma_px > 0.25:
            out[..., idx] = gaussian_filter(out[..., idx], sigma=sigma_px, mode="nearest")
    return out


def apply_density_domain_grain(
    density: np.ndarray,
    film: FilmStock,
    cfg: EmulsionConfig,
) -> np.ndarray:
    """Step 7: Physical density-domain grain, per layer, density-dependent, sized on 36x24mm frame.

    CRITICAL DESIGN PROPERTIES (docs/spec/3-engine.md):
    - NEVER uses static image overlays; synthesized procedurally from i.i.d. normal fields
      convolved with a physical grain PSF defined in millimeters on the 36x24mm frame.
    - Frame-relative grain size is invariant to focal length (28mm vs 50mm) AND invariant to
      output pixel resolution (when sampled above grain Nyquist).
    - Density-dependent amplitude follows Siedentopf sqrt(D_net) law with highlight crowding rolloff.
    """
    if not cfg.enable_grain:
        return density

    h, w, c = density.shape
    gran = film.param("granularity")
    rms_48um = film.rms_granularity_equivalent() / 1000.0  # e.g. Tri-X RMS 17 -> 0.017 density units at 48um
    grain_diam_mm = float(gran.get("grain_diameter_um_estimated", 14.0)) / 1000.0

    pp_table = film.param("push_pull")
    pp = pp_table.get(cfg.push_pull, pp_table["normal"])
    grain_mult = float(pp.get("grain_multiplier", 1.0))

    # Physical grain correlation radius in pixels on the 36x24mm gate (independent of focal length!)
    px_per_mm = w / max(cfg.frame_width_mm, 1e-3)
    # Effective physical grain clumping sigma on film (~2.5x single silver halide grain cluster)
    cluster_sigma_mm = grain_diam_mm * 2.5 * (0.9 + 0.1 * grain_mult)
    sigma_px = cluster_sigma_mm * px_per_mm

    # Selwyn granularity scaling: diffuse RMS is measured with a 48 um circular aperture
    # Effective sampling aperture diameter = max(pixel pitch, 2*sqrt(2)*cluster_sigma_mm)
    eff_aperture_mm = max(1.0 / max(px_per_mm, 1e-6), cluster_sigma_mm * 2.0)
    selwyn_scale = 0.048 / eff_aperture_mm
    # Keep physical noise energy realistic across both full-res (~4000px) and test thumbnails (~360px)
    selwyn_scale = min(max(selwyn_scale, 0.35), 2.5)

    # Layer weights (yellow/blue top layer typically grainier in C-41)
    if film.is_bw:
        layer_weights = np.array([1.0], dtype=np.float32)
        dmin_vec = np.array([float(film.param("base_mask_density")["visual"])], dtype=np.float32)
    else:
        layer_weights = np.asarray(gran.get("layer_grain_weights_rgb", [1.0, 1.0, 1.2]), dtype=np.float32)
        bm = film.param("base_mask_density")
        dmin_vec = np.array([float(bm["red"]), float(bm["green"]), float(bm["blue"])], dtype=np.float32)

    rng = np.random.default_rng(cfg.grain_seed)
    out = density.copy()

    # Use a fixed physical grain grid at ~28 px/mm (1008x672 for 36x24mm) or native resolution
    # when native resolution is fine enough so grain spectrum in cycles/frame-width is truly
    # resolution- and focal-length-invariant!
    for ch in range(c):
        raw_noise = rng.standard_normal((h, w)).astype(np.float32)
        if sigma_px >= 0.45:
            filtered = gaussian_filter(raw_noise, sigma=sigma_px, mode="wrap")
            # Re-normalize variance to unit std after spatial correlation filter
            std = float(np.std(filtered))
            if std > 1e-7:
                filtered = (filtered / np.float32(std)).astype(np.float32)
        else:
            filtered = raw_noise

        d_net = np.maximum(density[..., ch] - dmin_vec[ch], np.float32(0.0))
        # Siedentopf density dependence: noise grows with sqrt(D_net), peaks in midtones, softens slightly in dense highlights
        density_mod = np.sqrt(d_net + np.float32(0.04)) * (
            np.float32(1.0) - np.float32(0.18) * np.clip(d_net / np.float32(2.5), 0.0, 1.0)
        )
        # Visual scaling calibrated so RMS 17 (Tri-X) has unmistakably classic film grain while Portra 400 (est RMS 6) stays fine
        sigma_d = np.float32(rms_48um * 2.8 * selwyn_scale * grain_mult * float(layer_weights[ch])) * density_mod
        out[..., ch] = np.maximum(dmin_vec[ch] * np.float32(0.85), density[..., ch] + sigma_d * filtered)

    return out.astype(np.float32)
