"""Stage 3: Physical lens optics (distortion, vignetting, bloom/flare, depth-of-field, gyro motion blur)."""

from __future__ import annotations

import math
from dataclasses import dataclass

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates


@dataclass(frozen=True)
class LensProfile:
    id: str
    name: str
    focal_length_mm: float
    max_aperture: float
    min_aperture: float
    aperture_blades: int
    distortion_k1: float
    vignette_strength: float
    flare_strength: float
    min_focus_distance_m: float
    source_camera: str  # "wide_26mm" or "tele_77mm"


LENS_CATALOG: dict[str, LensProfile] = {
    # SLR interchangeable lenses (SPEC Section 4)
    "slr_28_f28": LensProfile("slr_28_f28", "28mm f/2.8", 28.0, 2.8, 22.0, 6, -0.028, 0.38, 0.06, 0.30, "wide_26mm"),
    "slr_35_f20": LensProfile("slr_35_f20", "35mm f/2", 35.0, 2.0, 22.0, 7, -0.015, 0.32, 0.05, 0.30, "wide_26mm"),
    "slr_50_f14": LensProfile("slr_50_f14", "50mm f/1.4", 50.0, 1.4, 22.0, 7, -0.008, 0.28, 0.07, 0.45, "wide_26mm"),
    "slr_85_f18": LensProfile("slr_85_f18", "85mm f/1.8", 85.0, 1.8, 22.0, 8, 0.006, 0.24, 0.04, 0.85, "tele_77mm"),
    "slr_135_f28": LensProfile("slr_135_f28", "135mm f/2.8", 135.0, 2.8, 22.0, 9, 0.010, 0.22, 0.04, 1.30, "tele_77mm"),
    # Point-and-Shoot bodies (SPEC Section 5)
    "pns_35_f28": LensProfile("pns_35_f28", "35mm f/2.8 PnS", 35.0, 2.8, 16.0, 5, -0.022, 0.42, 0.08, 0.45, "wide_26mm"),
    "pns_zoom_38": LensProfile("pns_zoom_38", "38mm f/3.8 Zoom", 38.0, 3.8, 16.0, 5, -0.032, 0.45, 0.09, 0.60, "wide_26mm"),
    "pns_zoom_50": LensProfile("pns_zoom_50", "50mm f/5.0 Zoom", 50.0, 5.0, 16.0, 5, -0.010, 0.38, 0.08, 0.65, "wide_26mm"),
    "pns_zoom_80": LensProfile("pns_zoom_80", "80mm f/7.2 Zoom", 80.0, 7.2, 22.0, 5, 0.014, 0.34, 0.08, 0.85, "tele_77mm"),
    "pns_zoom_90": LensProfile("pns_zoom_90", "90mm f/8.0 Zoom", 90.0, 8.0, 22.0, 5, 0.018, 0.36, 0.09, 0.90, "tele_77mm"),
}


def circle_of_confusion_mm(
    focal_length_mm: float,
    aperture_f: float,
    focus_distance_m: float,
    subject_distance_m: np.ndarray,
) -> np.ndarray:
    """Thin-lens Circle of Confusion diameter in mm on a 36x24mm frame."""
    f = focal_length_mm
    s = max(focus_distance_m * 1000.0, f * 2.0)
    d = np.maximum(subject_distance_m * 1000.0, f * 1.1)
    coc = (f * f) / (aperture_f * max(s - f, 1.0)) * np.abs(d - s) / d
    return coc.astype(np.float32)


def apply_optics(
    linear_rgb: np.ndarray,
    lens: LensProfile | None = None,
    aperture_f: float | None = None,
    focus_distance_m: float = 2.0,
    depth_map_m: np.ndarray | None = None,
    gyro_motion_px: tuple[float, float] = (0.0, 0.0),
    enable_optics: bool = True,
) -> np.ndarray:
    """Stage 3: Applies distortion, vignetting, optical bloom/flare, thin-lens DOF, and motion blur."""
    if not enable_optics or lens is None:
        return linear_rgb.astype(np.float32, copy=False)

    img = linear_rgb.astype(np.float32, copy=True)
    h, w, _ = img.shape
    eff_f = max(lens.max_aperture, aperture_f if aperture_f is not None else lens.max_aperture)
    open_factor = max(0.0, min(1.0, (lens.max_aperture / eff_f) ** 1.5))

    # 1. Radial Brown-Conrady distortion (k1)
    if abs(lens.distortion_k1) > 1e-4 and h >= 16 and w >= 16:
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        cx, cy = (w - 1) * 0.5, (h - 1) * 0.5
        norm = math.hypot(cx, cy)
        nx = (xx - cx) / norm
        ny = (yy - cy) / norm
        r2 = nx * nx + ny * ny
        scale = 1.0 + lens.distortion_k1 * r2
        sx = cx + nx * scale * norm
        sy = cy + ny * scale * norm
        distorted = np.empty_like(img)
        for c in range(3):
            distorted[..., c] = map_coordinates(img[..., c], [sy, sx], order=1, mode="nearest")
        img = distorted

    # 2. Optical thin-lens Depth-of-Field blur (when depth map provided)
    if depth_map_m is not None and depth_map_m.shape[:2] == (h, w):
        coc_mm = circle_of_confusion_mm(lens.focal_length_mm, eff_f, focus_distance_m, depth_map_m)
        px_per_mm = w / 36.0
        sigma_px = np.clip(coc_mm * px_per_mm * 0.4, 0.0, 12.0)
        max_sig = float(np.max(sigma_px))
        if max_sig > 0.4:
            # 4-layer smooth depth stratification for accurate near/far bokeh transition
            levels = [0.0, max_sig * 0.33, max_sig * 0.66, max_sig]
            layers = [img] + [
                np.stack([gaussian_filter(img[..., c], sigma=s) for c in range(3)], axis=-1)
                for s in levels[1:]
            ]
            t = np.clip(sigma_px / max_sig, 0.0, 1.0) * 3.0
            idx0 = np.clip(np.floor(t).astype(np.int32), 0, 2)
            frac = (t - idx0)[..., None]
            out_dof = np.zeros_like(img)
            for k in range(3):
                mask = (idx0 == k)[..., None]
                out_dof += np.where(mask, layers[k] * (1.0 - frac) + layers[k + 1] * frac, 0.0)
            img = out_dof.astype(np.float32)

    # 3. Gyroscope motion blur (slow shutter camera shake)
    dx, dy = gyro_motion_px
    mag = math.hypot(dx, dy)
    if mag >= 0.75:
        steps = max(3, min(19, int(round(mag * 2.0)) | 1))
        acc = np.zeros_like(img)
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        for s in np.linspace(-0.5, 0.5, steps):
            sx = np.clip(xx + float(dx * s), 0, w - 1)
            sy = np.clip(yy + float(dy * s), 0, h - 1)
            for c in range(3):
                acc[..., c] += map_coordinates(img[..., c], [sy, sx], order=1, mode="nearest")
        img = (acc / float(steps)).astype(np.float32)

    # 4. Optical bloom / veiling glare on specular highlights (> 1.0 linear)
    if lens.flare_strength > 0.0:
        bright = np.maximum(img - 1.0, 0.0)
        if float(np.max(bright)) > 1e-4:
            sigma_bloom = max(1.0, (w / 36.0) * 0.65)
            bloom = np.stack([gaussian_filter(bright[..., c], sigma=sigma_bloom) for c in range(3)], axis=-1)
            img = img + bloom * np.float32(lens.flare_strength * (0.5 + 0.5 * open_factor))

    # 5. Physical vignetting (cos^4 natural falloff + mechanical barrel vignetting wide open)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    cx, cy = (w - 1) * 0.5, (h - 1) * 0.5
    nx = (xx - cx) / max(cx, 1.0)
    ny = (yy - cy) / max(cy, 1.0)
    r2 = (nx * nx + ny * ny) * 0.5
    # Mechanical vignetting fades out as lens stops down by 2 stops
    eff_vig = lens.vignette_strength * (0.35 + 0.65 * open_factor)
    vig_map = np.clip(1.0 - eff_vig * r2 - 0.12 * eff_vig * (r2 * r2), 0.25, 1.0)
    img *= vig_map[:, :, None]

    return np.maximum(img, 0.0).astype(np.float32)
