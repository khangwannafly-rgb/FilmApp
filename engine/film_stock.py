"""Film stock JSON loader, schema validator, and sensitometric curve evaluator."""

from __future__ import annotations

import json
import math
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import numpy as np
from scipy.interpolate import PchipInterpolator

DEFAULT_FILMS_DIR = Path(__file__).resolve().parent.parent / "films"
VALID_CONFIDENCE = {"datasheet", "measured", "estimated"}


@dataclass(frozen=True)
class FilmStock:
    data: dict[str, Any]
    source_path: Path | None = None

    @property
    def id(self) -> str:
        return str(self.data["id"])

    @property
    def display_name(self) -> str:
        return str(self.data["display_name"])

    @property
    def process(self) -> str:
        return str(self.data["process"]["value"])

    @property
    def film_type(self) -> str:
        if "film_type" in self.data:
            return str(self.data["film_type"]).lower()
        p = self.process.upper()
        if p == "BW":
            return "bw"
        if p in ("E-6", "K-14"):
            return "slide"
        if p == "C-41" and "density_bw" in self.data.get("characteristic_curve", {}):
            return "bw_c41"
        if p == "ECN-2":
            return "cinema"
        return "color_negative"

    @property
    def is_bw(self) -> bool:
        return self.film_type in ("bw", "bw_c41") or self.process.upper() == "BW"

    @property
    def is_bw_c41(self) -> bool:
        return self.film_type == "bw_c41" or (self.process.upper() == "C-41" and "density_bw" in self.data.get("characteristic_curve", {}))

    @property
    def is_slide(self) -> bool:
        return self.process.upper() in ("E-6", "K-14")

    @property
    def is_k14(self) -> bool:
        return self.process.upper() == "K-14"

    @property
    def is_ecn2(self) -> bool:
        return self.process.upper() == "ECN-2"

    @property
    def is_color_negative(self) -> bool:
        return self.process.upper() in ("C-41", "ECN-2") and not self.is_bw

    @property
    def is_approximate(self) -> bool:
        return bool(self.data.get("approximate", False))

    @property
    def iso_true(self) -> float:
        return float(self.data["iso_true"]["value"])

    @property
    def color_balance_kelvin(self) -> float:
        return float(self.data["color_balance_kelvin"]["value"])

    @property
    def logH_ref(self) -> float:
        return float(self.data["characteristic_curve"]["logH_ref"])

    @property
    def base_mask_rgb_density(self) -> np.ndarray:
        return np.array(self.data["spectral_dye_density"]["base_mask_rgb_density"], dtype=np.float32)

    def dmin_rgb(self) -> np.ndarray:
        cc = self.data["characteristic_curve"]
        if self.is_bw:
            d0 = float(cc["density_bw"][0])
            return np.array([d0, d0, d0], dtype=np.float32)
        if self.is_slide:
            # Slide: Dmin is at HIGH exposure (minimum density = clear highlight)
            return np.array([
                float(min(cc["density_r"])),
                float(min(cc["density_g"])),
                float(min(cc["density_b"])),
            ], dtype=np.float32)
        return np.array([
            float(min(cc["density_r"])),
            float(min(cc["density_g"])),
            float(min(cc["density_b"])),
        ], dtype=np.float32)

    def evaluate_characteristic_curve(
        self,
        logH_rgb: np.ndarray,
        process_mode: str = "normal",
    ) -> np.ndarray:
        """Evaluate H&D characteristic curve D(log10 H) with push/pull/cross-process support."""
        cc = self.data["characteristic_curve"]
        logH_axis = np.asarray(cc["logH"], dtype=np.float64)
        pp_modes = self.data.get("push_pull", {}).get("modes", {})
        mode_cfg = pp_modes.get(process_mode, pp_modes.get("normal", {}))

        if self.is_bw:
            dev_key = mode_cfg.get("d76_curve_key", "normal")
            if dev_key != "normal" and "developer_curves_d76" in cc and dev_key in cc["developer_curves_d76"]:
                d_curve = np.asarray(cc["developer_curves_d76"][dev_key], dtype=np.float64)
            else:
                d_curve = np.asarray(cc["density_bw"], dtype=np.float64)
                speed_shift = float(mode_cfg.get("speed_shift_logH", 0.0))
                contrast_scale = float(mode_cfg.get("contrast_scale", 1.0))
                dmin_delta = float(mode_cfg.get("dmin_delta", 0.0))
                d0 = float(np.min(d_curve))
                d_curve = d0 + dmin_delta + (d_curve - d0) * contrast_scale
                logH_axis = logH_axis + speed_shift

            interp = PchipInterpolator(logH_axis, d_curve, extrapolate=False)
            x_clamped = np.clip(logH_rgb[..., 0].astype(np.float64), logH_axis[0], logH_axis[-1])
            d_bw = interp(x_clamped).astype(np.float32)
            return np.stack([d_bw, d_bw, d_bw], axis=-1)

        # Color (C-41 Negative or E-6 Slide)
        curves = [
            np.asarray(cc["density_r"], dtype=np.float64),
            np.asarray(cc["density_g"], dtype=np.float64),
            np.asarray(cc["density_b"], dtype=np.float64),
        ]
        speed_shift = float(mode_cfg.get("speed_shift_logH", 0.0))
        contrast_scale = float(mode_cfg.get("contrast_scale", 1.0))
        dmin_delta = float(mode_cfg.get("dmin_delta", 0.0))
        ch_contrasts = mode_cfg.get("channel_contrast", [contrast_scale] * 3)
        ch_shifts = mode_cfg.get("channel_shift_logH", [speed_shift] * 3)

        out = np.empty_like(logH_rgb, dtype=np.float32)
        for c in range(3):
            y_base = curves[c]
            y_min = float(np.min(y_base))
            y_mod = y_min + dmin_delta + (y_base - y_min) * float(ch_contrasts[c])
            x_mod = logH_axis + float(ch_shifts[c])
            interp = PchipInterpolator(x_mod, y_mod, extrapolate=False)
            x_clamped = np.clip(logH_rgb[..., c].astype(np.float64), x_mod[0], x_mod[-1])
            out[..., c] = interp(x_clamped).astype(np.float32)
        return out

    def reciprocity_effective_multiplier(self, shutter_seconds: float) -> np.ndarray:
        """Returns effective exposure multiplier (<= 1.0 when reciprocity fails) per RGB channel."""
        if shutter_seconds <= 0:
            return np.ones(3, dtype=np.float32)
        rec = self.data.get("reciprocity", {})

        # Table-based reciprocity (e.g., Tri-X 400 F-4017 p.2, Ilford, E-6)
        if "indicated_seconds" in rec and "aperture_compensation_stops" in rec:
            t_pts = np.log10(np.asarray(rec["indicated_seconds"], dtype=np.float64))
            stops = np.asarray(rec["aperture_compensation_stops"], dtype=np.float64)
            log_t = math.log10(shutter_seconds)
            loss_stops = float(np.interp(log_t, t_pts, stops))
            # Optional per-channel color shift on long exposures
            ch_shift = np.zeros(3, dtype=np.float64)
            if shutter_seconds > 1.0 and "color_shift_per_decade_ev" in rec:
                decades = max(0.0, math.log10(shutter_seconds))
                ch_shift = np.asarray(rec["color_shift_per_decade_ev"], dtype=np.float64) * decades
            mult = np.power(2.0, -(loss_stops + ch_shift))
            return mult.astype(np.float32)

        # Range + Schwarzschild extension (Portra 400, Gold 200, etc.)
        no_comp = rec.get("no_compensation_range_s", [0.0001, 1.0])
        if no_comp[0] <= shutter_seconds <= no_comp[1]:
            return np.ones(3, dtype=np.float32)

        ext = rec.get("long_exposure_extension", {})
        if shutter_seconds > float(ext.get("threshold_s", 1.0)):
            t0 = float(ext.get("threshold_s", 1.0))
            p = float(ext.get("schwarzschild_p", 0.86))
            eff_ratio = (shutter_seconds / t0) ** (p - 1.0)
            decades = math.log10(shutter_seconds / t0)
            ch_shift = np.asarray(ext.get("color_shift_per_decade_ev", [0.0, 0.0, 0.0]), dtype=np.float64) * decades
            mult = eff_ratio * np.power(2.0, -ch_shift)
            return mult.astype(np.float32)

        # Very short high-intensity reciprocity (< 1/10,000s)
        if shutter_seconds < no_comp[0]:
            decades_short = math.log10(no_comp[0] / shutter_seconds)
            return np.full(3, 2.0 ** (-0.25 * decades_short), dtype=np.float32)

        return np.ones(3, dtype=np.float32)


def validate_film_profile(data: dict[str, Any]) -> list[str]:
    """Validates SPEC Section 6 & Hard Rule 1 requirements (source & confidence on every parameter)."""
    errors: list[str] = []
    required_top = [
        "id",
        "display_name",
        "iso_true",
        "color_balance_kelvin",
        "process",
        "supported_exposures",
        "characteristic_curve",
        "spectral_sensitivity",
        "spectral_dye_density",
        "granularity",
        "mtf",
        "reciprocity",
        "halation",
        "dir_couplers",
        "push_pull",
    ]
    for key in required_top:
        if key not in data:
            errors.append(f"Missing top-level field: {key}")

    sourced_sections = [
        "iso_true",
        "color_balance_kelvin",
        "process",
        "supported_exposures",
        "characteristic_curve",
        "spectral_sensitivity",
        "spectral_dye_density",
        "granularity",
        "mtf",
        "reciprocity",
        "halation",
        "dir_couplers",
        "push_pull",
    ]
    for sec in sourced_sections:
        block = data.get(sec)
        if not isinstance(block, dict):
            errors.append(f"Section {sec} must be an object with source and confidence")
            continue
        if not block.get("source"):
            errors.append(f"Section {sec} missing non-empty 'source'")
        if block.get("confidence") not in VALID_CONFIDENCE:
            errors.append(f"Section {sec} has invalid confidence '{block.get('confidence')}'")

    cc = data.get("characteristic_curve", {})
    logH = cc.get("logH", [])
    if len(logH) < 5:
        errors.append("characteristic_curve.logH must have at least 5 points")
    elif any(logH[i] >= logH[i + 1] for i in range(len(logH) - 1)):
        errors.append("characteristic_curve.logH must be strictly increasing")

    return errors


def load_film_stock(film_id_or_path: str | Path, films_dir: Path = DEFAULT_FILMS_DIR) -> FilmStock:
    p = Path(film_id_or_path)
    if not p.exists():
        p = films_dir / f"{film_id_or_path}.json"
    if not p.exists():
        raise FileNotFoundError(f"Film profile not found: {film_id_or_path}")
    data = json.loads(p.read_text(encoding="utf-8"))
    errs = validate_film_profile(data)
    if errs:
        raise ValueError(f"Invalid film profile {p.name}: " + "; ".join(errs))
    return FilmStock(data=data, source_path=p)


def list_film_stocks(films_dir: Path = DEFAULT_FILMS_DIR) -> list[FilmStock]:
    stocks: list[FilmStock] = []
    for p in sorted(films_dir.glob("*.json")):
        stocks.append(load_film_stock(p))
    return stocks
