"""Step 8: Optical paper print, film scanner (warm/cool/neutral), slide direct, and B&W paper contrast."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Tuple

import numpy as np

from .film_stock import FilmStock
from .io_utils import linear_to_srgb
from .spectral import CIE_CMF, WAVELENGTHS_NM, XYZ_TO_SRGB, cie_daylight_spd


@dataclass(frozen=True)
class OutputConfig:
    mode: str = "print"            # "print" | "scan_neutral" | "scan_warm" | "scan_cool"
    bw_paper_grade: float = 2.5    # B&W multigrade paper contrast: 0.0 (very soft) .. 5.0 (very hard)
    exposure_compensation_stops: float = 0.0  # Darkroom enlarger / scanner exposure trim
    viewing_kelvin: float = 5500.0 # Slide light-table / print viewing illuminant


def _negative_spectral_transmittance(
    density_rgb: np.ndarray,
    film: FilmStock,
) -> np.ndarray:
    """Synthesize negative spectral transmittance T(λ) from developed RGB layer densities
    using the film's published spectral-dye-density curves and orange mask D_min(λ)."""
    sdd = film.param("spectral_dye_density")
    wl_sdd = np.asarray(sdd["wavelength_nm"], dtype=np.float64)
    d_min_spec = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(sdd["d_min"], dtype=np.float64))  # (31,)

    unit = sdd["unit_dyes_estimated"]
    c_dye = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(unit["cyan"], dtype=np.float64))
    m_dye = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(unit["magenta"], dtype=np.float64))
    y_dye = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(unit["yellow"], dtype=np.float64))
    dye_basis = np.stack([c_dye, m_dye, y_dye], axis=0).astype(np.float32)  # (3, 31)

    # Convert Status M RGB densities -> net analytical C, M, Y dye concentrations
    bm = film.param("base_mask_density")
    dmin_rgb = np.array([float(bm["red"]), float(bm["green"]), float(bm["blue"])], dtype=np.float32)
    ref_mid = film.middle_gray_reference_density()
    mid_net_rgb = np.array([
        max(ref_mid["red"] - float(bm["red"]), 0.05),
        max(ref_mid["green"] - float(bm["green"]), 0.05),
        max(ref_mid["blue"] - float(bm["blue"]), 0.05),
    ], dtype=np.float32)
    mid_weights = np.asarray(unit["midscale_weights_cmy"], dtype=np.float32)
    scale_cmy = mid_weights / mid_net_rgb  # maps Status M net density -> physical dye concentration

    net_rgb = np.maximum(density_rgb - dmin_rgb[None, None, :], np.float32(0.0))
    conc = net_rgb * scale_cmy[None, None, :]  # (H, W, 3)

    # Total spectral optical density D(λ) = D_min(λ) + c_C*D_C(λ) + c_M*D_M(λ) + c_Y*D_Y(λ)
    spec_d = d_min_spec.astype(np.float32)[None, None, :] + np.tensordot(conc, dye_basis, axes=([2], [0]))
    return np.power(np.float32(10.0), -spec_d)


def _ra4_paper_curve(log_e: np.ndarray, contrast: float = 2.6, dmax: float = 2.15, dmin: float = 0.05) -> np.ndarray:
    """Smooth physical RA-4 chromogenic print paper H-D curve -> linear reflectance [0..1].

    Higher `log_e` (more light hitting paper from thin shadow areas of negative) produces
    higher print density (darker print). Calibrated so log_e = 0 yields 18% reflectance.
    """
    target_d = dmin + 0.744727  # -log10(0.18) = 0.744727 above paper white Dmin
    target_frac = (target_d - dmin) / max(dmax - dmin, 1e-4)
    shift = np.log(1.0 / target_frac - 1.0) / contrast
    d_print = dmin + (dmax - dmin) / (1.0 + np.exp(-contrast * (log_e - shift)))
    refl = np.power(10.0, -(d_print - dmin))
    return np.clip(refl, 0.0, 1.0).astype(np.float32)


def _render_color_negative_print(
    density_rgb: np.ndarray,
    film: FilmStock,
    cfg: OutputConfig,
) -> np.ndarray:
    """Optical darkroom print: enlarger lamp + color-head filtration -> negative T(λ) -> RA-4 paper."""
    # Narrow RA-4 photographic paper spectral sensitivities (blue ~455nm, green ~540nm, red ~655nm)
    wl = WAVELENGTHS_NM
    p_r = np.exp(-0.5 * ((wl - 655.0) / 22.0) ** 2)
    p_g = np.exp(-0.5 * ((wl - 540.0) / 20.0) ** 2)
    p_b = np.exp(-0.5 * ((wl - 455.0) / 20.0) ** 2)
    paper_sens = np.stack([p_r, p_g, p_b], axis=1).astype(np.float32)  # (31, 3)

    lamp = cie_daylight_spd(3200.0, wl).astype(np.float32)  # tungsten halogen enlarger lamp

    # Calibrate enlarger color-head filtration on the film's exact midscale neutral negative
    ref_mid = film.middle_gray_reference_density()
    mid_patch = np.array([[[ref_mid["red"], ref_mid["green"], ref_mid["blue"]]]], dtype=np.float32)
    t_mid = _negative_spectral_transmittance(mid_patch, film)  # (1, 1, 31)
    mid_paper_e = (t_mid[0, 0] * lamp) @ paper_sens  # (3,)
    # Enlarger filter pack normalizes neutral 18% gray negative to log_e = 0 on all 3 paper layers
    filter_gain = (1.0 / np.maximum(mid_paper_e, 1e-9)) * np.float32(2.0 ** cfg.exposure_compensation_stops)

    t_neg = _negative_spectral_transmittance(density_rgb, film)  # (H, W, 31)
    # Combine lamp, paper sensitivity, and color-head gain into a single (31, 3) matrix
    eff_paper_mat = (lamp[:, None] * paper_sens) * filter_gain[None, :]
    paper_e = np.tensordot(t_neg, eff_paper_mat, axes=([2], [0]))  # (H, W, 3)
    log_e = np.log10(np.maximum(paper_e, np.float32(1e-8)))

    # RA-4 paper characteristic curve -> linear print reflectance
    linear_print = _ra4_paper_curve(log_e, contrast=2.75, dmax=2.15, dmin=0.05)
    return linear_print


def _render_color_negative_scan(
    density_rgb: np.ndarray,
    film: FilmStock,
    cfg: OutputConfig,
) -> np.ndarray:
    """Film scanner (Noritsu/Frontier-inspired): LED transmittance -> mask inversion -> warm/cool/neutral grade."""
    wl = WAVELENGTHS_NM
    # Narrow RGB LED scanner light source (635nm, 535nm, 455nm)
    s_r = np.exp(-0.5 * ((wl - 635.0) / 14.0) ** 2)
    s_g = np.exp(-0.5 * ((wl - 535.0) / 14.0) ** 2)
    s_b = np.exp(-0.5 * ((wl - 455.0) / 14.0) ** 2)
    scan_mat = np.stack([s_r, s_g, s_b], axis=1).astype(np.float32)
    scan_mat /= np.sum(scan_mat, axis=0, keepdims=True)

    ref_mid = film.middle_gray_reference_density()
    mid_patch = np.array([[[ref_mid["red"], ref_mid["green"], ref_mid["blue"]]]], dtype=np.float32)
    t_mid = _negative_spectral_transmittance(mid_patch, film)
    mid_scan = t_mid[0, 0] @ scan_mat

    t_neg = _negative_spectral_transmittance(density_rgb, film)
    scan_t = np.tensordot(t_neg, scan_mat, axes=([2], [0]))

    # Higher negative density = lower scan_t = brighter positive scene -> pass log10(scan_t/mid_scan)
    # directly into the paper-style response where negative log_e maps to bright positive output
    log_paper_e = np.log10(np.maximum(scan_t / np.maximum(mid_scan[None, None, :], 1e-8), np.float32(1e-7)))
    log_paper_e = log_paper_e - np.float32(cfg.exposure_compensation_stops * np.log10(2.0))

    # Scanner tone curve (slightly wider latitude than optical print paper)
    linear_scan = _ra4_paper_curve(log_paper_e, contrast=2.25, dmax=2.30, dmin=0.04)

    if cfg.mode == "scan_warm":
        wb_trim = np.array([1.05, 1.01, 0.92], dtype=np.float32)
        linear_scan = np.clip(linear_scan * wb_trim[None, None, :], 0.0, 1.0)
    elif cfg.mode == "scan_cool":
        wb_trim = np.array([0.94, 1.01, 1.06], dtype=np.float32)
        linear_scan = np.clip(linear_scan * wb_trim[None, None, :], 0.0, 1.0)

    return linear_scan.astype(np.float32)


def _render_slide_direct(
    density_rgb: np.ndarray,
    film: FilmStock,
    cfg: OutputConfig,
) -> np.ndarray:
    """E-6 reversal slide: skips printing completely; projects direct dye transmittance onto viewing light."""
    # Direct dye transmittance through C, M, Y slide dyes (higher density = darker positive!)
    sdd = film.param("spectral_dye_density")
    if "unit_dyes_estimated" in sdd:
        wl_sdd = np.asarray(sdd["wavelength_nm"], dtype=np.float64)
        unit = sdd["unit_dyes_estimated"]
        c_dye = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(unit["cyan"], dtype=np.float64))
        m_dye = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(unit["magenta"], dtype=np.float64))
        y_dye = np.interp(WAVELENGTHS_NM, wl_sdd, np.asarray(unit["yellow"], dtype=np.float64))
        dye_basis = np.stack([c_dye, m_dye, y_dye], axis=0).astype(np.float32)  # (3, 31)

        illum = cie_daylight_spd(cfg.viewing_kelvin, WAVELENGTHS_NM).astype(np.float32)
        # White reference (clear film base Dmin)
        bm = film.param("base_mask_density")
        dmin = np.array([float(bm["red"]), float(bm["green"]), float(bm["blue"])], dtype=np.float32)
        net_d = np.maximum(density_rgb - dmin[None, None, :], np.float32(0.0))
        spec_d = np.tensordot(net_d, dye_basis, axes=([2], [0]))
        t_slide = np.power(np.float32(10.0), -spec_d)

        # Integrate against CIE CMFs -> XYZ -> linear sRGB normalized to viewing illuminant white
        white_xyz = (illum @ CIE_CMF.astype(np.float32))
        xyz = np.tensordot(t_slide * illum[None, None, :], CIE_CMF.astype(np.float32), axes=([2], [0]))
        xyz = xyz / max(float(white_xyz[1]), 1e-8)
        rgb = np.tensordot(xyz, XYZ_TO_SRGB.astype(np.float32).T, axes=([2], [0]))
        return np.clip(rgb, 0.0, 1.0).astype(np.float32)

    # Fallback direct channel transmittance if no spectral dye basis present
    bm = film.param("base_mask_density")
    dmin = np.array([float(bm["red"]), float(bm["green"]), float(bm["blue"])], dtype=np.float32)
    t_rgb = np.power(np.float32(10.0), -np.maximum(density_rgb - dmin[None, None, :], np.float32(0.0)))
    return np.clip(t_rgb, 0.0, 1.0).astype(np.float32)


def _render_bw_paper(
    density_vis: np.ndarray,
    film: FilmStock,
    cfg: OutputConfig,
) -> np.ndarray:
    """B&W darkroom multigrade paper print with selectable contrast grade (0..5, default 2.5)."""
    d_mid = film.middle_gray_reference_density()["visual"]
    d_vis = density_vis[..., 0] if density_vis.ndim == 3 else density_vis

    # Enlarger exposure onto paper: log_e = -(D_neg - D_mid) + exposure_trim
    # (Higher negative density = less light reaches paper = brighter positive print!)
    #Wait: positive print reflectance increases when negative density is HIGHER!
    # So paper exposure is LOWER when negative density is HIGHER -> paper gets LESS black = BRIGHTER!
    # Therefore: higher paper_log_e = darker paper print; we pass -log_e into reflectance curve:
    grade = float(np.clip(cfg.bw_paper_grade, 0.0, 5.0))
    # Map paper grade 0..5 -> logistic slope on negative density (0 -> soft ~1.5, 2.5 -> normal ~2.8, 5 -> hard ~5.2)
    paper_slope = 1.5 + 0.52 * grade + 0.044 * (grade ** 2)

    # Relative positive tone coordinate (0 at mid-gray, positive for highlights, negative for shadows)
    rel_pos = (d_vis - np.float32(d_mid)) + np.float32(cfg.exposure_compensation_stops * np.log10(2.0) * 0.6)
    # Invert sign for paper density: brighter scene (rel_pos > 0) -> lower paper print density (whiter paper)
    dmax = 2.15
    dmin = 0.05
    target_d = dmin + 0.744727  # 18% reflectance at rel_pos = 0
    target_frac = (target_d - dmin) / (dmax - dmin)
    shift = -np.log(1.0 / target_frac - 1.0) / paper_slope
    d_paper = dmin + (dmax - dmin) / (1.0 + np.exp(paper_slope * (rel_pos - shift)))
    refl = np.clip(np.power(10.0, -(d_paper - dmin)), 0.0, 1.0).astype(np.float32)
    return np.stack([refl, refl, refl], axis=-1)


def render_output(
    density: np.ndarray,
    film: FilmStock,
    cfg: OutputConfig,
) -> Tuple[np.ndarray, np.ndarray]:
    """Step 8: Convert film density into (linear_rgb_01, srgb_01)."""
    if film.is_slide:
        linear_out = _render_slide_direct(density, film, cfg)
    elif film.is_bw:
        linear_out = _render_bw_paper(density, film, cfg)
    elif cfg.mode == "print":
        linear_out = _render_color_negative_print(density, film, cfg)
    elif cfg.mode in ("scan_neutral", "scan_warm", "scan_cool"):
        linear_out = _render_color_negative_scan(density, film, cfg)
    else:
        raise ValueError(f"Unknown output mode '{cfg.mode}'")

    srgb_out = linear_to_srgb(linear_out)
    return linear_out.astype(np.float32), srgb_out.astype(np.float32)
