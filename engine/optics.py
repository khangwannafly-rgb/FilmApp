"""Step 3: Physical lens optics in scene-linear light (docs/spec/3-engine.md).

Includes radial distortion, natural cos^4 + mechanical vignetting, optical bloom,
veiling glare/flare, depth-based near DOF (optional depth map), and motion blur hook.
All effects default cleanly to physically neutral when disabled/zeroed for calibration tests.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Optional

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates


@dataclass(frozen=True)
class OpticsConfig:
    enabled: bool = False
    distortion_k1: float = 0.0          # Brown-Conrady radial distortion k1
    vignetting_strength: float = 0.0    # 0 = off, typical 0.15..0.45 corner falloff
    bloom_threshold: float = 1.5        # Scene-linear threshold above diffuse white
    bloom_strength: float = 0.0         # Fraction of blurred excess added back
    bloom_sigma_mm: float = 0.45        # Physical sigma on 36x24mm frame (mm)
    flare_strength: float = 0.0         # Broad veiling glare from bright sources
    dof_aperture_f: Optional[float] = None
    dof_focus_distance_m: Optional[float] = None
    dof_focal_length_mm: float = 50.0
    motion_blur_dx_px: float = 0.0      # Simple linear gyro-vector motion blur hook
    motion_blur_dy_px: float = 0.0
    frame_width_mm: float = 36.0


def apply_radial_distortion(img: np.ndarray, k1: float) -> np.ndarray:
    if abs(k1) < 1e-6:
        return img
    h, w, c = img.shape
    cy = (h - 1) * 0.5
    cx = (w - 1) * 0.5
    norm = max(cx, cy, 1.0)
    yy, xx = np.meshgrid(np.arange(h, dtype=np.float32), np.arange(w, dtype=np.float32), indexing="ij")
    nx = (xx - cx) / norm
    ny = (yy - cy) / norm
    r2 = nx * nx + ny * ny
    scale = 1.0 + np.float32(k1) * r2
    src_x = cx + nx * scale * norm
    src_y = cy + ny * scale * norm
    out = np.empty_like(img, dtype=np.float32)
    for ch in range(c):
        out[..., ch] = map_coordinates(img[..., ch], [src_y, src_x], order=1, mode="nearest")
    return out


def apply_vignetting(img: np.ndarray, strength: float) -> np.ndarray:
    if strength <= 0.0:
        return img
    h, w, _ = img.shape
    yy = np.linspace(-1.0, 1.0, h, dtype=np.float32)[:, None]
    xx = np.linspace(-1.0, 1.0, w, dtype=np.float32)[None, :]
    r2 = (xx * xx + yy * yy) * np.float32(0.5)  # 0 at center, 1 at corners
    # Physical cos^4 approximation: 1 / (1 + a*r^2)^2
    falloff = np.power(1.0 / (1.0 + np.float32(strength) * r2), 2.0, dtype=np.float32)
    return (img * falloff[..., None]).astype(np.float32)


def apply_bloom_and_flare(img: np.ndarray, cfg: OpticsConfig) -> np.ndarray:
    out = img
    px_per_mm = img.shape[1] / max(cfg.frame_width_mm, 1e-3)
    if cfg.bloom_strength > 0.0:
        excess = np.maximum(out - np.float32(cfg.bloom_threshold), np.float32(0.0))
        sigma_px = max(0.5, cfg.bloom_sigma_mm * px_per_mm)
        blurred = np.empty_like(excess)
        for ch in range(3):
            blurred[..., ch] = gaussian_filter(excess[..., ch], sigma=sigma_px, mode="nearest")
        out = out + np.float32(cfg.bloom_strength) * blurred
    if cfg.flare_strength > 0.0:
        # Wide veiling glare from bright scene regions
        sigma_wide = max(4.0, 3.0 * px_per_mm)
        veiling = np.empty_like(out)
        for ch in range(3):
            veiling[..., ch] = gaussian_filter(out[..., ch], sigma=sigma_wide, mode="nearest")
        out = out + np.float32(cfg.flare_strength) * veiling
    return out.astype(np.float32)


def apply_near_dof(
    img: np.ndarray,
    depth_meters: Optional[np.ndarray],
    cfg: OpticsConfig,
) -> np.ndarray:
    """Thin-lens circle-of-confusion layered blur when a LiDAR/CoreML depth map is supplied."""
    if depth_meters is None or cfg.dof_aperture_f is None or cfg.dof_focus_distance_m is None:
        return img
    if cfg.dof_aperture_f <= 0 or cfg.dof_focus_distance_m <= 0:
        return img

    h, w, _ = img.shape
    depth = np.asarray(depth_meters, dtype=np.float32)
    if depth.shape != (h, w):
        yy = np.linspace(0, depth.shape[0] - 1, h, dtype=np.float32)
        xx = np.linspace(0, depth.shape[1] - 1, w, dtype=np.float32)
        gy, gx = np.meshgrid(yy, xx, indexing="ij")
        depth = map_coordinates(depth, [gy, gx], order=1, mode="nearest")

    f_m = cfg.dof_focal_length_mm * 1e-3
    s_focus = cfg.dof_focus_distance_m
    n_ap = cfg.dof_aperture_f
    px_per_m = (w / (cfg.frame_width_mm * 1e-3))

    valid_d = np.where(np.isfinite(depth) & (depth > 0.05), depth, s_focus)
    # Thin-lens CoC diameter on 36mm sensor (meters)
    coc_m = (f_m * f_m / max(n_ap * max(s_focus - f_m, 1e-3), 1e-6)) * (
        np.abs(valid_d - s_focus) / np.maximum(valid_d, 0.05)
    )
    sigma_map_px = np.clip(coc_m * px_per_m * 0.4, 0.0, 12.0)
    max_sigma = float(np.max(sigma_map_px))
    if max_sigma < 0.35:
        return img

    # 3-level soft depth blend (deterministic, mirrors future Metal separable blur pyramid)
    levels = [0.0, max_sigma * 0.35, max_sigma * 0.7, max_sigma]
    blurred = [img]
    for s in levels[1:]:
        b = np.empty_like(img)
        for ch in range(3):
            b[..., ch] = gaussian_filter(img[..., ch], sigma=s, mode="nearest")
        blurred.append(b)

    out = np.zeros_like(img)
    for i in range(len(levels) - 1):
        lo, hi = levels[i], levels[i + 1]
        mask = (sigma_map_px >= lo) & (sigma_map_px <= hi if i == len(levels) - 2 else sigma_map_px < hi)
        if np.any(mask):
            t = np.clip((sigma_map_px - lo) / max(hi - lo, 1e-6), 0.0, 1.0)[..., None]
            out = np.where(mask[..., None], (1.0 - t) * blurred[i] + t * blurred[i + 1], out)
    return out.astype(np.float32)


def apply_motion_blur(img: np.ndarray, dx_px: float, dy_px: float) -> np.ndarray:
    dist = float(np.hypot(dx_px, dy_px))
    if dist < 0.5:
        return img
    steps = max(3, min(15, int(round(dist * 2.0)) | 1))
    h, w, c = img.shape
    yy, xx = np.meshgrid(np.arange(h, dtype=np.float32), np.arange(w, dtype=np.float32), indexing="ij")
    acc = np.zeros_like(img, dtype=np.float32)
    offsets = np.linspace(-0.5, 0.5, steps, dtype=np.float32)
    for t in offsets:
        sx = xx + t * np.float32(dx_px)
        sy = yy + t * np.float32(dy_px)
        for ch in range(c):
            acc[..., ch] += map_coordinates(img[..., ch], [sy, sx], order=1, mode="nearest")
    return (acc / np.float32(steps)).astype(np.float32)


def apply_optics(
    linear_rgb: np.ndarray,
    cfg: OpticsConfig,
    depth_meters: Optional[np.ndarray] = None,
) -> np.ndarray:
    """Apply Step 3 optics in scene-linear light."""
    if not cfg.enabled:
        return linear_rgb.astype(np.float32, copy=False)
    img = linear_rgb.astype(np.float32, copy=False)
    img = apply_radial_distortion(img, cfg.distortion_k1)
    img = apply_vignetting(img, cfg.vignetting_strength)
    img = apply_near_dof(img, depth_meters, cfg)
    img = apply_motion_blur(img, cfg.motion_blur_dx_px, cfg.motion_blur_dy_px)
    img = apply_bloom_and_flare(img, cfg)
    return np.maximum(img, np.float32(0.0))
