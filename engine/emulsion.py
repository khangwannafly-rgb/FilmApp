"""Stages 5, 6, 7: Halation in exposure domain, MTF/H&D/DIR emulsion model, and 36x24mm-scaled density grain."""

from __future__ import annotations

import math

import numpy as np
from scipy.ndimage import gaussian_filter

from .film_stock import FilmStock
from .filters import OpticalFilter
from .spectral import linear_rgb_to_emulsion_logH

FILM_GATE_WIDTH_MM = 36.0


def apply_halation_exposure(linear_exposed_rgb: np.ndarray, stock: FilmStock) -> np.ndarray:
    """Stage 5: Physical red/orange reflection halation in linear exposure space.

    Kernel radius is strictly defined in millimeters on the 36x24mm film gate.
    """
    hal = stock.data.get("halation", {})
    strength = float(hal.get("strength", 0.0))
    radius_mm = float(hal.get("radius_mm_36x24", 0.22))
    if strength <= 0.0 or radius_mm <= 0.0:
        return linear_exposed_rgb.astype(np.float32, copy=False)

    h, w, _ = linear_exposed_rgb.shape
    px_per_mm = w / FILM_GATE_WIDTH_MM
    sigma_px = max(0.5, radius_mm * px_per_mm)

    tint = np.asarray(hal.get("tint_rgb", [1.0, 0.28, 0.05]), dtype=np.float32)
    # Only bright light penetrating emulsion reflects off film base (soft threshold above mid-gray)
    lum = (
        0.2126 * linear_exposed_rgb[..., 0]
        + 0.7152 * linear_exposed_rgb[..., 1]
        + 0.0722 * linear_exposed_rgb[..., 2]
    )
    excess = np.maximum(lum - np.float32(0.45), np.float32(0.0))
    if float(np.max(excess)) <= 1e-6:
        return linear_exposed_rgb.astype(np.float32, copy=False)

    # Two-scale physical scatter PSF (tight inner halo + broad reflection skirt)
    scatter = 0.65 * gaussian_filter(excess, sigma=sigma_px) + 0.35 * gaussian_filter(excess, sigma=sigma_px * 2.4)
    halo = scatter[:, :, None] * tint[None, None, :] * np.float32(strength)
    return (linear_exposed_rgb + halo).astype(np.float32)


def _mtf_f50_cycles_per_mm(freqs: list[float], responses: list[float]) -> float:
    f_arr = np.asarray(freqs, dtype=np.float64)
    r_arr = np.asarray(responses, dtype=np.float64)
    for i in range(len(r_arr) - 1):
        if r_arr[i] >= 50.0 >= r_arr[i + 1]:
            t = (50.0 - r_arr[i]) / min(r_arr[i + 1] - r_arr[i], -1e-6)
            return float(f_arr[i] + t * (f_arr[i + 1] - f_arr[i]))
    return float(f_arr[-1])


def apply_film_mtf_and_adjacency(logH_rgb: np.ndarray, stock: FilmStock) -> np.ndarray:
    """Stage 6b (spatial): Applies physical film MTF blur (per emulsion layer) + chemical adjacency edge boost."""
    mtf = stock.data.get("mtf", {})
    freqs = mtf.get("cycles_per_mm")
    if not freqs:
        return logH_rgb.astype(np.float32, copy=False)

    h, w, _ = logH_rgb.shape
    if w < 16 or h < 16:
        return logH_rgb.astype(np.float32, copy=False)

    px_per_mm = w / FILM_GATE_WIDTH_MM
    out = logH_rgb.astype(np.float32, copy=True)

    dir_cfg = stock.data.get("dir_couplers", {})
    adj_strength = float(dir_cfg.get("adjacency_strength", 0.0))
    adj_radius_px = max(0.4, float(dir_cfg.get("adjacency_radius_mm", 0.05)) * px_per_mm)

    if stock.is_bw:
        resp = mtf.get("response_bw", [100.0] * len(freqs))
        f50 = _mtf_f50_cycles_per_mm(freqs, resp)
        # Gaussian MTF(f) = exp(-2 * pi^2 * sigma_mm^2 * f^2) = 0.5 => sigma_mm = sqrt(ln2 / 2) / (pi * f50)
        sigma_mm = math.sqrt(math.log(2.0) / 2.0) / (math.pi * max(f50, 5.0))
        sigma_px = sigma_mm * px_per_mm
        blurred = gaussian_filter(out[..., 0], sigma=sigma_px) if sigma_px > 0.15 else out[..., 0]
        if adj_strength > 0.0:
            low = gaussian_filter(blurred, sigma=adj_radius_px)
            blurred = blurred + np.float32(adj_strength) * (blurred - low)
        return np.stack([blurred, blurred, blurred], axis=-1).astype(np.float32)

    keys = ["response_r", "response_g", "response_b"]
    for c, key in enumerate(keys):
        resp = mtf.get(key)
        if not resp:
            continue
        f50 = _mtf_f50_cycles_per_mm(freqs, resp)
        sigma_mm = math.sqrt(math.log(2.0) / 2.0) / (math.pi * max(f50, 5.0))
        sigma_px = sigma_mm * px_per_mm
        ch = gaussian_filter(out[..., c], sigma=sigma_px) if sigma_px > 0.15 else out[..., c]
        if adj_strength > 0.0 and max(resp) > 100.0:
            # Overshoot proportional to datasheet peak MTF > 100%
            boost = min(0.25, adj_strength * ((max(resp) - 100.0) / 15.0 + 0.5))
            low = gaussian_filter(ch, sigma=adj_radius_px)
            ch = ch + np.float32(boost) * (ch - low)
        out[..., c] = ch
    return out


def apply_dir_couplers(density_rgb: np.ndarray, stock: FilmStock) -> np.ndarray:
    """Stage 6c: Interlayer DIR coupler color inhibition in net-density space.

    Row sums of the interlayer matrix equal 1.0, so neutral gray density (equal net density relative to mid-gray)
    is strictly preserved while chromatic differences undergo real chemical inhibition.
    """
    if stock.is_bw:
        return density_rgb
    mat = stock.data.get("dir_couplers", {}).get("interlayer_matrix")
    if not mat:
        return density_rgb

    M = np.asarray(mat, dtype=np.float32)
    # Normalize around neutral curve reference at logH_ref so Gray Card 18% density stays anchored to datasheet!
    ref_logH = np.full((1, 1, 3), stock.logH_ref, dtype=np.float32)
    d_ref = stock.evaluate_characteristic_curve(ref_logH, process_mode="normal")[0, 0]
    delta_d = density_rgb - d_ref[None, None, :]
    inhibited = np.einsum("...j,ij->...i", delta_d, M)
    return (d_ref[None, None, :] + inhibited).astype(np.float32)


def expose_and_develop_density(
    linear_exposed_rgb: np.ndarray,
    stock: FilmStock,
    process_mode: str = "normal",
    apply_mtf: bool = True,
    optical_filter: OpticalFilter | None = None,
    compensate_scalar_factor: bool = False,
) -> np.ndarray:
    """Stage 6 full pass: Spectral upsampling -> emulsion logH -> MTF -> H&D curve -> DIR couplers."""
    logH = linear_rgb_to_emulsion_logH(
        linear_exposed_rgb,
        stock,
        optical_filter=optical_filter,
        compensate_scalar_factor=compensate_scalar_factor,
    )
    if apply_mtf:
        logH = apply_film_mtf_and_adjacency(logH, stock)
    density = stock.evaluate_characteristic_curve(logH, process_mode=process_mode)
    density = apply_dir_couplers(density, stock)
    return density.astype(np.float32)


def _exact_gaussian_variance_norm(sigma_px: float) -> float:
    """Returns sqrt(sum(k^2)) for a 2D separable truncated Gaussian kernel matching scipy.ndimage.gaussian_filter."""
    if sigma_px <= 1e-4:
        return 1.0
    radius = int(4.0 * sigma_px + 0.5)
    x = np.arange(-radius, radius + 1, dtype=np.float64)
    k1d = np.exp(-0.5 * (x / sigma_px) ** 2)
    k1d /= np.sum(k1d)
    norm_1d = math.sqrt(float(np.sum(k1d * k1d)))
    return norm_1d * norm_1d  # 2D separable: sqrt(sum(k_x^2) * sum(k_y^2))


def apply_film_grain_density(
    density_rgb: np.ndarray,
    stock: FilmStock,
    process_mode: str = "normal",
    seed: int = 42,
    enable_grain: bool = True,
) -> np.ndarray:
    """Stage 7: Physical film grain synthesized in DENSITY domain, scaled strictly to 36x24mm film gate.

    NO overlay textures!
    - Grain physical size (micrometers on 36x24mm frame) is independent of pixel resolution (e.g. 28mm vs 50mm crop).
    - Density-dependent amplitude follows silver halide / dye cloud statistics: rises with net density and rolls off in Dmax.
    """
    if not enable_grain:
        return density_rgb.astype(np.float32, copy=False)

    h, w, _ = density_rgb.shape
    gran = stock.data.get("granularity", {})
    mp = gran.get("model_params", {})
    pp_modes = stock.data.get("push_pull", {}).get("modes", {})
    grain_scale = float(pp_modes.get(process_mode, {}).get("grain_scale", 1.0))

    clump_um = float(mp.get("grain_clump_um", 11.0)) * (0.9 + 0.1 * grain_scale)
    gamma_dep = float(mp.get("density_dependence_gamma", 0.48))

    # Physical clump sigma in pixels proportional to pixels-per-mm on 36x24mm gate!
    px_per_mm = w / FILM_GATE_WIDTH_MM
    sigma_px = (clump_um / 1000.0) * px_per_mm * 0.5
    var_norm = _exact_gaussian_variance_norm(sigma_px)

    rng = np.random.default_rng(seed)
    dmin = stock.dmin_rgb()

    def make_correlated_noise() -> np.ndarray:
        raw = rng.standard_normal((h, w), dtype=np.float32)
        if sigma_px > 0.15:
            filt = gaussian_filter(raw, sigma=sigma_px, mode="reflect")
            return (filt / np.float32(max(var_norm, 1e-6))).astype(np.float32)
        return raw

    if stock.is_bw:
        sigma_d = float(mp.get("sigma_density_bw", 0.030)) * grain_scale
        d_net = np.maximum(density_rgb[..., 0] - dmin[0], np.float32(0.0))
        # Silver halide density dependence: proportional to sqrt(D_net) with saturation at high D
        envelope = np.power(np.clip(d_net, 0.02, 2.5), gamma_dep) * np.exp(-0.18 * d_net)
        noise = make_correlated_noise() * np.float32(sigma_d) * envelope
        out_ch = np.maximum(density_rgb[..., 0] + noise, dmin[0] * np.float32(0.95))
        return np.stack([out_ch, out_ch, out_ch], axis=-1).astype(np.float32)

    sigmas = [
        float(mp.get("sigma_density_r", 0.016)) * grain_scale,
        float(mp.get("sigma_density_g", 0.018)) * grain_scale,
        float(mp.get("sigma_density_b", 0.022)) * grain_scale,
    ]
    # Small shared luminance clump correlation (interlayer photon/structure coupling) + independent layer dye clouds
    shared = make_correlated_noise()
    out = density_rgb.astype(np.float32, copy=True)
    for c in range(3):
        layer_n = make_correlated_noise()
        combined = np.float32(0.35) * shared + np.float32(math.sqrt(1.0 - 0.35**2)) * layer_n
        d_net = np.maximum(out[..., c] - dmin[c], np.float32(0.0))
        envelope = np.power(np.clip(d_net, 0.02, 2.8), gamma_dep) * np.exp(-0.16 * d_net)
        out[..., c] = np.maximum(out[..., c] + combined * np.float32(sigmas[c]) * envelope, dmin[c] * np.float32(0.95))
    return out
