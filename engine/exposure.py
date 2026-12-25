"""Stages 2 & 4: Fixed film white balance (NO AWB) and exact SPEC Section 7 virtual exposure + reciprocity."""

from __future__ import annotations

import math

import numpy as np

from .film_stock import FilmStock

# Bradford chromatic adaptation matrices (XYZ <-> LMS)
_M_BRADFORD = np.array([
    [0.8951, 0.2664, -0.1614],
    [-0.7502, 1.7135, 0.0367],
    [0.0389, -0.0685, 1.0296],
], dtype=np.float64)
_M_BRADFORD_INV = np.linalg.inv(_M_BRADFORD)

# Linear sRGB (D65) <-> CIE XYZ
_SRGB_TO_XYZ = np.array([
    [0.4124564, 0.3575761, 0.1804375],
    [0.2126729, 0.7151522, 0.0721750],
    [0.0193339, 0.1191920, 0.9503041],
], dtype=np.float64)
_XYZ_TO_SRGB = np.linalg.inv(_SRGB_TO_XYZ)


def cct_to_xy(kelvin: float) -> tuple[float, float]:
    """Planckian/CIE daylight chromaticity approximation for 2000K..15000K."""
    t = float(np.clip(kelvin, 2000.0, 15000.0))
    if t <= 4000.0:
        x = -0.2661239e9 / (t**3) - 0.2343589e6 / (t**2) + 0.8776956e3 / t + 0.179910
    else:
        x = -3.0258469e9 / (t**3) + 2.1070379e6 / (t**2) + 0.2226347e3 / t + 0.240390
    if t <= 2222.0:
        y = -1.1063814 * (x**3) - 1.34811020 * (x**2) + 2.18555832 * x - 0.20219683
    elif t <= 4000.0:
        y = -0.9549476 * (x**3) - 1.37418593 * (x**2) + 2.09137015 * x - 0.16748867
    else:
        y = 3.0817580 * (x**3) - 5.87338670 * (x**2) + 3.75112997 * x - 0.37001483
    return x, y


def xy_to_xyz(x: float, y: float) -> np.ndarray:
    return np.array([x / y, 1.0, (1.0 - x - y) / y], dtype=np.float64)


def fixed_film_white_balance_matrix(scene_kelvin: float, film_balance_kelvin: float) -> np.ndarray:
    """Stage 2: Compute fixed Bradford white-balance matrix from scene illuminant to film's fixed balance.

    Unlike digital AWB, if a daylight film (5500K) shoots under tungsten light (3200K),
    the scene remains authentically warm/orange; tungsten film (3200K) in daylight (5500K) turns cool/blue!
    """
    src_xyz = xy_to_xyz(*cct_to_xy(film_balance_kelvin))
    dst_xyz = xy_to_xyz(*cct_to_xy(scene_kelvin))
    src_lms = _M_BRADFORD @ src_xyz
    dst_lms = _M_BRADFORD @ dst_xyz
    scale = np.diag(dst_lms / np.maximum(src_lms, 1e-6))
    adapt_xyz = _M_BRADFORD_INV @ scale @ _M_BRADFORD
    mat_rgb = _XYZ_TO_SRGB @ adapt_xyz @ _SRGB_TO_XYZ
    return mat_rgb.astype(np.float32)


def apply_fixed_film_white_balance(
    linear_rgb: np.ndarray,
    scene_kelvin: float,
    film_balance_kelvin: float,
) -> np.ndarray:
    """Stage 2: Applies film's fixed color balance (NEVER auto white balance)."""
    if abs(scene_kelvin - film_balance_kelvin) < 1.0:
        return linear_rgb.astype(np.float32, copy=False)
    mat = fixed_film_white_balance_matrix(scene_kelvin, film_balance_kelvin)
    out = np.einsum("...j,ij->...i", linear_rgb.astype(np.float32), mat)
    return np.maximum(out, 0.0).astype(np.float32)


def ev100_scene(
    aperture_phone: float,
    shutter_phone_s: float,
    iso_phone: float,
    exposure_target_offset: float = 0.0,
) -> float:
    """SPEC Section 7 exact formula:
    EV100_canh = log2(N_dt^2 / t_dt) - log2(ISO_dt / 100)
    """
    raw_ev = math.log2((aperture_phone * aperture_phone) / shutter_phone_s) - math.log2(iso_phone / 100.0)
    return raw_ev - exposure_target_offset


def delta_stop(
    ev100_canh: float,
    iso_film_true: float,
    aperture_virtual: float,
    shutter_virtual_s: float,
) -> float:
    """SPEC Section 7 exact formula:
    delta_stop = EV100_canh + log2(ISO_phim / 100) - log2(N^2 / t)
    delta_stop > 0 means overexposure.
    """
    return ev100_canh + math.log2(iso_film_true / 100.0) - math.log2((aperture_virtual * aperture_virtual) / shutter_virtual_s)


def metered_shutter_seconds(
    ev100_canh: float,
    dial_iso: float,
    aperture_virtual: float,
) -> float:
    """Light meter recommendation based on camera ISO dial (which does NOT change true film ISO)."""
    target_ev = ev100_canh + math.log2(dial_iso / 100.0)
    return (aperture_virtual * aperture_virtual) / (2.0 ** target_ev)


def apply_exposure_reciprocity_and_multi(
    linear_rgb: np.ndarray,
    delta_stops: float,
    shutter_virtual_s: float,
    stock: FilmStock,
    extra_exposures: list[tuple[np.ndarray, float, float]] | None = None,
    back_opened_light_leak_ev: float = 0.0,
    light_leak_seed: int = 0,
) -> np.ndarray:
    """Stage 4: Applies delta_stop, reciprocity failure, additive multiple exposure, and physical back-open light leak.

    NO overlay textures: light leak is computed analytically as an exponential edge fog gradient in linear exposure space,
    and is strictly zero unless back_opened_light_leak_ev > 0.
    """
    rec_mult = stock.reciprocity_effective_multiplier(shutter_virtual_s)
    gain = np.float32(2.0 ** delta_stops) * rec_mult
    exposed = np.maximum(linear_rgb.astype(np.float32), 0.0) * gain[None, None, :]

    if extra_exposures:
        for extra_img, extra_delta, extra_shutter in extra_exposures:
            e_rec = stock.reciprocity_effective_multiplier(extra_shutter)
            e_gain = np.float32(2.0 ** extra_delta) * e_rec
            exposed = exposed + np.maximum(extra_img.astype(np.float32), 0.0) * e_gain[None, None, :]

    if back_opened_light_leak_ev > 0.0:
        h, w, _ = exposed.shape
        rng = np.random.default_rng(light_leak_seed)
        x = np.linspace(0.0, 1.0, w, dtype=np.float32)[None, :]
        y = np.linspace(0.0, 1.0, h, dtype=np.float32)[:, None]
        # Physical light intrusion through film gate edge / hinge gap (warm orange/red through backing)
        edge_side = 0.0 if rng.random() < 0.5 else 1.0
        dist = np.abs(x - edge_side)
        band_y = 0.7 + 0.3 * np.sin(y * math.pi * (1.2 + float(rng.random())))
        leak_spatial = np.exp(-dist * 5.5) * band_y
        leak_power = np.float32(0.18 * (2.0 ** back_opened_light_leak_ev))
        leak_tint = np.array([1.0, 0.35, 0.08], dtype=np.float32) if not stock.is_bw else np.array([1.0, 1.0, 1.0], dtype=np.float32)
        exposed = exposed + (leak_spatial[:, :, None] * leak_power * leak_tint[None, None, :])

    return exposed.astype(np.float32)
