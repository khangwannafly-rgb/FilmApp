"""Stage 3: Data-driven physical lens optics (distortion/fisheye, lateral CA, flare/bloom,
swirly/soft-focus/plastic/pinhole traits, thin-lens DOF, gyro motion blur, and vignetting).
Reads all lens definitions dynamically from lenses/*.json — adding a lens needs zero code.
"""

from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import numpy as np
from scipy.ndimage import gaussian_filter, map_coordinates

DEFAULT_LENSES_DIR = Path(__file__).resolve().parent.parent / "lenses"


def physical_camera_for_focal_length(focal_length_mm: float) -> str:
    """SPEC 6-features.md §2: <26mm ultrawide (13mm), 26-76mm wide (26mm), 77mm+ tele (77mm)."""
    if focal_length_mm < 26.0:
        return "ultrawide_13mm"
    if focal_length_mm < 77.0:
        return "wide_26mm"
    return "tele_77mm"


def nominal_sensor_focal_mm(source_camera: str) -> float:
    if source_camera == "ultrawide_13mm":
        return 13.0
    if source_camera == "tele_77mm":
        return 77.0
    return 26.0


def effective_output_megapixels(focal_length_mm: float) -> float:
    """Estimates effective 3:2 output MP from iPhone 13 Pro 12MP physical sensor (4032x2688 = 10.84MP at 1.0x)."""
    cam = physical_camera_for_focal_length(focal_length_mm)
    base_focal = nominal_sensor_focal_mm(cam)
    crop = max(1.0, focal_length_mm / base_focal)
    return 10.838 / (crop * crop)


@dataclass(frozen=True)
class LensProfile:
    id: str
    brand: str
    display_name: str
    camera_category: str  # "slr", "pns_fixed", "pns_zoom"
    is_zoom: bool
    focal_length_mm: float
    focal_length_min_mm: float
    focal_length_max_mm: float
    max_aperture: float
    max_aperture_tele: float
    min_aperture: float
    aperture_stops: tuple[float, ...]
    aperture_blades: int
    min_focus_distance_m: float
    source_camera: str
    specs_source: str
    # Rendering traits (labeled "estimated" unless lab-measured)
    rendering_confidence: str = "estimated"
    projection: str = "rectilinear"  # "rectilinear" or "fisheye"
    distortion_k1: float = 0.0
    distortion_k2: float = 0.0
    vignette_strength: float = 0.30
    chromatic_aberration: float = 0.0
    flare_strength: float = 0.05
    bokeh_style: str = "standard"  # "standard", "swirly", "soft_focus", "plastic", "pinhole"
    bokeh_swirl: float = 0.0
    bokeh_softness: float = 0.0
    edge_softness: float = 0.0
    round_number: int = 1

    @property
    def name(self) -> str:
        return self.display_name

    def max_aperture_at(self, focal_mm: float) -> float:
        if not self.is_zoom or self.focal_length_max_mm <= self.focal_length_min_mm:
            return self.max_aperture
        t = (focal_mm - self.focal_length_min_mm) / (self.focal_length_max_mm - self.focal_length_min_mm)
        t = max(0.0, min(1.0, t))
        return round(self.max_aperture + (self.max_aperture_tele - self.max_aperture) * t, 1)


def _lens_from_dict(data: dict[str, Any]) -> LensProfile:
    r = data.get("rendering", {})
    focal = float(data["focal_length_mm"])
    return LensProfile(
        id=str(data["id"]),
        brand=str(data["brand"]),
        display_name=str(data["display_name"]),
        camera_category=str(data.get("camera_category", "slr")),
        is_zoom=bool(data.get("is_zoom", False)),
        focal_length_mm=focal,
        focal_length_min_mm=float(data.get("focal_length_min_mm", focal)),
        focal_length_max_mm=float(data.get("focal_length_max_mm", focal)),
        max_aperture=float(data["aperture_min_f"]),
        max_aperture_tele=float(data.get("aperture_min_f_tele", data["aperture_min_f"])),
        min_aperture=float(data["aperture_max_f"]),
        aperture_stops=tuple(float(x) for x in data.get("aperture_stops", [data["aperture_min_f"]])),
        aperture_blades=int(data["aperture_blades"]),
        min_focus_distance_m=float(data["min_focus_distance_m"]),
        source_camera=str(data.get("source_camera", physical_camera_for_focal_length(focal))),
        specs_source=str(data["specs_source"]),
        rendering_confidence=str(r.get("confidence", "estimated")),
        projection=str(r.get("projection", "rectilinear")),
        distortion_k1=float(r.get("distortion_k1", 0.0)),
        distortion_k2=float(r.get("distortion_k2", 0.0)),
        vignette_strength=float(r.get("vignette_strength", 0.30)),
        chromatic_aberration=float(r.get("chromatic_aberration", 0.0)),
        flare_strength=float(r.get("flare_strength", 0.05)),
        bokeh_style=str(r.get("bokeh_style", "standard")),
        bokeh_swirl=float(r.get("bokeh_swirl", 0.0)),
        bokeh_softness=float(r.get("bokeh_softness", 0.0)),
        edge_softness=float(r.get("edge_softness", 0.0)),
        round_number=int(data.get("round", 1)),
    )


def load_lens_catalog(lenses_dir: Path = DEFAULT_LENSES_DIR) -> dict[str, LensProfile]:
    catalog: dict[str, LensProfile] = {}
    if lenses_dir.exists():
        for p in sorted(lenses_dir.glob("*.json")):
            data = json.loads(p.read_text(encoding="utf-8"))
            prof = _lens_from_dict(data)
            catalog[prof.id] = prof
    # Legacy ID aliases for backward compatibility with older scripts/tests
    aliases = {
        "slr_28_f28": "nikon_28_f28",
        "slr_35_f20": "leica_r_summicron_35_f2",
        "slr_50_f14": "zeiss_planar_50_f14",
        "slr_85_f18": "zeiss_planar_85_f14",
        "slr_135_f28": "zeiss_sonnar_135_f28",
        "pns_35_f28": "pns_fixed_35",
    }
    for old_id, new_id in aliases.items():
        if old_id not in catalog and new_id in catalog:
            catalog[old_id] = catalog[new_id]
    return catalog


LENS_CATALOG: dict[str, LensProfile] = load_lens_catalog()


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
    """Stage 3: Applies distortion/fisheye, lateral chromatic aberration, optical blur traits
    (swirly, soft-focus, plastic edge softness, pinhole diffraction), thin-lens DOF,
    gyro motion blur, flare/bloom, and vignetting."""
    if not enable_optics or lens is None:
        return linear_rgb.astype(np.float32, copy=False)

    img = linear_rgb.astype(np.float32, copy=True)
    h, w, _ = img.shape
    eff_f = max(lens.max_aperture, aperture_f if aperture_f is not None else lens.max_aperture)
    open_factor = max(0.0, min(1.0, (lens.max_aperture / eff_f) ** 1.5))

    # 1. Radial Distortion / Fisheye Projection + Lateral Chromatic Aberration
    has_geom = abs(lens.distortion_k1) > 1e-4 or abs(lens.distortion_k2) > 1e-4 or lens.projection == "fisheye"
    has_ca = abs(lens.chromatic_aberration) > 1e-5
    if (has_geom or has_ca) and h >= 16 and w >= 16:
        yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
        cx, cy = (w - 1) * 0.5, (h - 1) * 0.5
        norm = math.hypot(cx, cy)
        nx = (xx - cx) / max(norm, 1.0)
        ny = (yy - cy) / max(norm, 1.0)
        r2 = nx * nx + ny * ny
        if lens.projection == "fisheye":
            scale = 1.0 + lens.distortion_k1 * r2 + lens.distortion_k2 * (r2 * r2)
        else:
            scale = 1.0 + lens.distortion_k1 * r2 + lens.distortion_k2 * (r2 * r2)

        ca = lens.chromatic_aberration * (0.4 + 0.6 * open_factor)
        ch_scales = (scale * (1.0 + ca), scale, scale * (1.0 - ca))
        warped = np.empty_like(img)
        for c in range(3):
            sx = cx + nx * ch_scales[c] * norm
            sy = cy + ny * ch_scales[c] * norm
            warped[..., c] = map_coordinates(img[..., c], [sy, sx], order=1, mode="nearest")
        img = warped

    # 2. Pinhole diffraction / Soft-focus glow / Plastic edge softness / Swirly bokeh peripheral softness
    if lens.bokeh_style == "pinhole":
        sigma_diff = max(0.8, (w / 36.0) * 0.045)
        img = np.stack([gaussian_filter(img[..., c], sigma=sigma_diff) for c in range(3)], axis=-1).astype(np.float32)
    else:
        if lens.bokeh_softness > 0.01:
            sigma_sf = max(1.2, (w / 36.0) * 0.35)
            soft = np.stack([gaussian_filter(img[..., c], sigma=sigma_sf) for c in range(3)], axis=-1)
            w_sf = float(min(0.65, lens.bokeh_softness * (0.4 + 0.6 * open_factor)))
            img = (img * (1.0 - w_sf) + soft * w_sf).astype(np.float32)
        if (lens.edge_softness > 0.02 or lens.bokeh_swirl > 0.05) and h >= 16 and w >= 16:
            yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
            nx = (xx - (w - 1) * 0.5) / max((w - 1) * 0.5, 1.0)
            ny = (yy - (h - 1) * 0.5) / max((h - 1) * 0.5, 1.0)
            r2 = np.clip((nx * nx + ny * ny) * 0.5, 0.0, 1.0)
            edge_w = np.clip((r2 - 0.18) / 0.82, 0.0, 1.0) * float(max(lens.edge_softness, lens.bokeh_swirl * 0.45 * open_factor))
            sigma_edge = max(0.8, (w / 36.0) * 0.14)
            blurred = np.stack([gaussian_filter(img[..., c], sigma=sigma_edge) for c in range(3)], axis=-1)
            img = (img * (1.0 - edge_w[..., None]) + blurred * edge_w[..., None]).astype(np.float32)

    # 3. Optical thin-lens Depth-of-Field blur (when depth map provided)
    if depth_map_m is not None and depth_map_m.shape[:2] == (h, w) and lens.bokeh_style != "pinhole":
        coc_mm = circle_of_confusion_mm(lens.focal_length_mm, eff_f, focus_distance_m, depth_map_m)
        px_per_mm = w / 36.0
        sigma_px = np.clip(coc_mm * px_per_mm * 0.4, 0.0, 12.0)
        max_sig = float(np.max(sigma_px))
        if max_sig > 0.4:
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

    # 4. Gyroscope motion blur (slow shutter camera shake)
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

    # 5. Optical bloom / veiling glare on specular highlights (> 0.9 linear)
    if lens.flare_strength > 0.0:
        bright = np.maximum(img - 0.9, 0.0)
        if float(np.max(bright)) > 1e-4:
            sigma_bloom = max(1.0, (w / 36.0) * 0.65)
            bloom = np.stack([gaussian_filter(bright[..., c], sigma=sigma_bloom) for c in range(3)], axis=-1)
            img = img + bloom * np.float32(lens.flare_strength * (0.5 + 0.5 * open_factor))

    # 6. Physical vignetting (cos^4 natural falloff + mechanical barrel vignetting wide open)
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    cx, cy = (w - 1) * 0.5, (h - 1) * 0.5
    nx = (xx - cx) / max(cx, 1.0)
    ny = (yy - cy) / max(cy, 1.0)
    r2 = (nx * nx + ny * ny) * 0.5
    if lens.bokeh_style == "pinhole":
        # Natural cos^4(theta) falloff for 35mm pinhole
        cos2 = 1.0 / (1.0 + 0.65 * r2)
        vig_map = np.clip(cos2 * cos2, 0.18, 1.0)
    else:
        eff_vig = lens.vignette_strength * (0.35 + 0.65 * open_factor)
        vig_map = np.clip(1.0 - eff_vig * r2 - 0.12 * eff_vig * (r2 * r2), 0.18, 1.0)
    img *= vig_map[:, :, None]

    return np.maximum(img, 0.0).astype(np.float32)
