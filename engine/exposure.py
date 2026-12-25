"""Exact virtual exposure and reciprocity math (docs/spec/3-engine.md)."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Mapping, Optional

import numpy as np


@dataclass(frozen=True)
class MeterReading:
    """Metered phone exposure that calls the scene 18% middle gray correct.

    If the physical RAW capture was intentionally underexposed by `capture_underexposure_stops`
    (k > 0) to protect highlights, linear RAW values are first multiplied by 2^k before
    applying virtual exposure `delta`.
    """

    aperture_f: float
    shutter_seconds: float
    iso: float
    capture_underexposure_stops: float = 0.0


@dataclass(frozen=True)
class VirtualCameraSettings:
    """User-selected virtual film camera settings."""

    aperture_f: float
    shutter_seconds: float
    iso_dial: Optional[float] = None  # Only affects the meter, never changes film true ISO.


def compute_ev100(aperture_f: float, shutter_seconds: float, iso: float) -> float:
    """Compute scene luminance EV100 = log2(N^2 / t) - log2(ISO / 100)."""
    if aperture_f <= 0 or shutter_seconds <= 0 or iso <= 0:
        raise ValueError(
            f"aperture_f ({aperture_f}), shutter_seconds ({shutter_seconds}), and iso ({iso}) must be > 0"
        )
    return math.log2((aperture_f * aperture_f) / shutter_seconds) - math.log2(iso / 100.0)


def compute_delta_stops(
    meter: MeterReading,
    virtual: VirtualCameraSettings,
    true_film_iso: float,
) -> float:
    """Compute exact exposure offset in stops (delta > 0 = overexposed).

    Spec formula:
      EV100 = log2(Nd^2 / td) - log2(ISOd / 100)
      delta = EV100 + log2(ISOfilm / 100) - log2(N^2 / t)

    Note: `true_film_iso` is ALWAYS the loaded film's true ISO. `virtual.iso_dial`
    only affects what the camera light meter recommends to the photographer.
    """
    if true_film_iso <= 0:
        raise ValueError(f"true_film_iso ({true_film_iso}) must be > 0")
    if virtual.aperture_f <= 0 or virtual.shutter_seconds <= 0:
        raise ValueError("virtual aperture_f and shutter_seconds must be > 0")

    ev100 = compute_ev100(meter.aperture_f, meter.shutter_seconds, meter.iso)
    return ev100 + math.log2(true_film_iso / 100.0) - math.log2(
        (virtual.aperture_f * virtual.aperture_f) / virtual.shutter_seconds
    )


def metered_shutter_for_iso_dial(
    meter: MeterReading,
    virtual_aperture_f: float,
    iso_dial: float,
) -> float:
    """Shutter speed recommended by an in-camera meter set to `iso_dial`."""
    if virtual_aperture_f <= 0 or iso_dial <= 0:
        raise ValueError("virtual_aperture_f and iso_dial must be > 0")
    ev100 = compute_ev100(meter.aperture_f, meter.shutter_seconds, meter.iso)
    # Meter solves EV100 + log2(ISOdial/100) = log2(N^2 / t)
    ev_target = ev100 + math.log2(iso_dial / 100.0)
    return (virtual_aperture_f * virtual_aperture_f) / (2.0 ** ev_target)


def compute_iso_dial_exposure_shift(true_film_iso: float, iso_dial: float) -> float:
    """Expected exposure error (stops) when photographer follows meter set to `iso_dial`.

    Doubling the ISO dial (iso_dial = 2 * true_film_iso) and following the meter
    gives exactly -1.0 stop (1 stop underexposed).
    """
    if true_film_iso <= 0 or iso_dial <= 0:
        raise ValueError("ISOs must be > 0")
    return math.log2(true_film_iso / iso_dial)


def apply_capture_underexposure_compensation(
    linear_rgb: np.ndarray,
    capture_underexposure_stops: float,
) -> np.ndarray:
    """Multiply scene-linear RAW by 2^k when captured k stops under the meter."""
    if capture_underexposure_stops == 0.0:
        return linear_rgb.astype(np.float32, copy=False)
    gain = np.float32(2.0 ** capture_underexposure_stops)
    return (linear_rgb.astype(np.float32, copy=False) * gain).astype(np.float32, copy=False)


def reciprocity_effective_time(
    shutter_seconds: float,
    reciprocity_spec: Mapping[str, object],
) -> float:
    """Compute effective exposure time t_eff <= t_indicated for reciprocity law failure.

    Supports both:
    - piecewise stop-loss tables (`indicated_seconds` -> `exposure_loss_stops`)
    - power-law Schwarzschild fallback beyond `threshold_seconds`:
      t_eff = threshold * (t / threshold)^(1 / p)  for t > threshold (p >= 1).
    """
    if shutter_seconds <= 0:
        raise ValueError("shutter_seconds must be > 0")

    no_adj_max = float(reciprocity_spec.get("no_adjustment_max_seconds", 1.0))
    no_adj_min = float(reciprocity_spec.get("no_adjustment_min_seconds", 1e-4))
    if no_adj_min <= shutter_seconds <= no_adj_max:
        return shutter_seconds

    table = reciprocity_spec.get("table")
    if isinstance(table, dict) and table.get("indicated_seconds") and table.get("compensation_stops"):
        t_pts = np.asarray(table["indicated_seconds"], dtype=np.float64)
        loss_stops = np.asarray(table["compensation_stops"], dtype=np.float64)
        if shutter_seconds >= t_pts[0]:
            if shutter_seconds <= t_pts[-1]:
                stops_lost = float(
                    np.interp(math.log10(shutter_seconds), np.log10(t_pts), loss_stops)
                )
                return shutter_seconds * (2.0 ** (-stops_lost))
            # Extrapolate smoothly using last slope in log-time
            p = float(reciprocity_spec.get("schwarzschild_p", 1.25))
            t_last = float(t_pts[-1])
            t_eff_last = t_last * (2.0 ** (-float(loss_stops[-1])))
            return t_eff_last * ((shutter_seconds / t_last) ** (1.0 / max(p, 1.0)))

    if shutter_seconds > no_adj_max:
        p = float(reciprocity_spec.get("schwarzschild_p", 1.25))
        return no_adj_max * ((shutter_seconds / no_adj_max) ** (1.0 / max(p, 1.0)))

    # Ultra-short exposure (< no_adj_min)
    short_p = float(reciprocity_spec.get("short_schwarzschild_p", 1.0))
    if short_p <= 1.0:
        return shutter_seconds
    return no_adj_min * ((shutter_seconds / no_adj_min) ** short_p)


def reciprocity_exposure_factor(
    shutter_seconds: float,
    reciprocity_spec: Mapping[str, object],
) -> float:
    """Multiplicative linear exposure scale (<= 1.0) caused by reciprocity failure."""
    t_eff = reciprocity_effective_time(shutter_seconds, reciprocity_spec)
    return max(t_eff / shutter_seconds, 1e-6)
