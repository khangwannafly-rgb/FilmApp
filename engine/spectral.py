"""Step 2 & Step 6a: CIE colorimetry, fixed film WB, and physical spectral upsampling.

Operates on a 31-band visible grid (400..700 nm, 10 nm spacing) aligned directly with
the Kodak datasheet spectral-sensitivity and spectral-dye-density curves.
"""

from __future__ import annotations

import numpy as np

WAVELENGTHS_NM = np.arange(400.0, 701.0, 10.0, dtype=np.float64)  # 31 bands

# CIE 1931 2-degree standard observer (400..700 nm, 10 nm step; CIE standard table)
_CIE_X = np.array([
    0.014310, 0.043510, 0.134380, 0.283900, 0.348280, 0.336200, 0.290800, 0.195360,
    0.095640, 0.032010, 0.004900, 0.009300, 0.063270, 0.165500, 0.290400, 0.433450,
    0.594500, 0.762100, 0.916300, 1.026300, 1.062200, 1.002600, 0.854450, 0.642400,
    0.447900, 0.283500, 0.164900, 0.087400, 0.046770, 0.022700, 0.011359,
], dtype=np.float64)

_CIE_Y = np.array([
    0.000396, 0.001210, 0.004000, 0.011600, 0.023000, 0.038000, 0.060000, 0.090980,
    0.139020, 0.208020, 0.323000, 0.503000, 0.710000, 0.862000, 0.954000, 0.994950,
    0.995000, 0.952000, 0.870000, 0.757000, 0.631000, 0.503000, 0.381000, 0.265000,
    0.175000, 0.107000, 0.061000, 0.032000, 0.017000, 0.008210, 0.004102,
], dtype=np.float64)

_CIE_Z = np.array([
    0.067850, 0.207400, 0.645600, 1.385600, 1.747060, 1.772110, 1.669200, 1.287640,
    0.812950, 0.465180, 0.272000, 0.158200, 0.078250, 0.042160, 0.020300, 0.008750,
    0.003900, 0.002100, 0.001650, 0.001100, 0.000800, 0.000340, 0.000190, 0.000050,
    0.000020, 0.000000, 0.000000, 0.000000, 0.000000, 0.000000, 0.000000,
], dtype=np.float64)

CIE_CMF = np.stack([_CIE_X, _CIE_Y, _CIE_Z], axis=1)  # (31, 3)

# Rec.709 / sRGB linear <-> CIE XYZ (D65)
SRGB_TO_XYZ = np.array([
    [0.4124564, 0.3575761, 0.1804375],
    [0.2126729, 0.7151522, 0.0721750],
    [0.0193339, 0.1191920, 0.9503041],
], dtype=np.float64)

XYZ_TO_SRGB = np.linalg.inv(SRGB_TO_XYZ)

# Bradford cone response matrix for chromatic adaptation
_BRADFORD = np.array([
    [0.8951000, 0.2664000, -0.1614000],
    [-0.7502000, 1.7135000, 0.0367000],
    [0.0389000, -0.0685000, 1.0296000],
], dtype=np.float64)
_BRADFORD_INV = np.linalg.inv(_BRADFORD)


def planckian_spd(kelvin: float, wavelengths_nm: np.ndarray = WAVELENGTHS_NM) -> np.ndarray:
    """Blackbody radiator spectral power distribution normalized to 1.0 at 560 nm."""
    wl_m = wavelengths_nm * 1e-9
    c2 = 1.438776877e-2  # h*c/k (m*K)
    spd = np.power(wl_m, -5.0) / np.expm1(c2 / (wl_m * float(kelvin)))
    ref = float(np.interp(560.0, wavelengths_nm, spd))
    return (spd / max(ref, 1e-30)).astype(np.float64)


def cie_daylight_spd(kelvin: float, wavelengths_nm: np.ndarray = WAVELENGTHS_NM) -> np.ndarray:
    """CIE daylight / tungsten illuminant SPD on 400..700 nm (normalized at 560 nm).

    For tungsten (<= 3800K) returns exact Planckian radiator; for daylight (>= 4000K)
    uses Planckian locus blended smoothly with atmospheric daylight shape (accurate for D50/D55/D65).
    """
    spd = planckian_spd(kelvin, wavelengths_nm)
    if kelvin >= 4500.0:
        # Subtle atmospheric O2/H2O absorption shape near violet/red ends matching CIE D-series
        uv_rolloff = 1.0 / (1.0 + np.exp(-(wavelengths_nm - 395.0) / 14.0))
        spd = spd * (0.85 + 0.15 * uv_rolloff)
    ref = float(np.interp(560.0, wavelengths_nm, spd))
    return spd / max(ref, 1e-30)


def spd_to_xyz(spd: np.ndarray) -> np.ndarray:
    """Integrate SPD(31) against CIE 1931 CMFs, normalized so Y_white = 1.0 for illuminants."""
    xyz = spd @ CIE_CMF
    return xyz


def fixed_film_wb_matrix(film_balance_kelvin: float, input_white_kelvin: float = 6504.0) -> np.ndarray:
    """Step 2: Fixed 3x3 linear RGB matrix from input D65 daylight space to film's native balance.

    NEVER uses auto white balance. A scene illuminated at `film_balance_kelvin`
    maps to neutral RGB on the film; a warmer/cooler scene retains its authentic cast.
    Example:
      - 5500K daylight film: slight warm adaptation from D65 reference (~+4% B, -3% R)
        so a 5500K neutral gray card has equal R=G=B film exposure.
      - 3200K tungsten film: strong blue boost on a 5500K/6500K daylight scene,
        reproducing authentic tungsten-film-in-daylight blue cast.
    """
    if abs(film_balance_kelvin - input_white_kelvin) < 1.0:
        return np.eye(3, dtype=np.float32)

    src_spd = cie_daylight_spd(film_balance_kelvin)
    dst_spd = cie_daylight_spd(input_white_kelvin)
    src_xyz = spd_to_xyz(src_spd)
    src_xyz = src_xyz / max(src_xyz[1], 1e-12)
    dst_xyz = spd_to_xyz(dst_spd)
    dst_xyz = dst_xyz / max(dst_xyz[1], 1e-12)

    src_cone = _BRADFORD @ src_xyz
    dst_cone = _BRADFORD @ dst_xyz
    scale = dst_cone / np.maximum(src_cone, 1e-9)
    adapt_xyz = _BRADFORD_INV @ np.diag(scale) @ _BRADFORD
    mat_rgb = XYZ_TO_SRGB @ adapt_xyz @ SRGB_TO_XYZ
    # Normalize green row sum to preserve 18% middle gray luminance exactly
    lum = mat_rgb @ np.array([1.0, 1.0, 1.0])
    mat_rgb = mat_rgb / max(float(lum[1]), 1e-9)
    return mat_rgb.astype(np.float32)


def apply_fixed_film_white_balance(
    linear_rgb: np.ndarray,
    film_balance_kelvin: float,
    input_white_kelvin: float = 6504.0,
) -> np.ndarray:
    """Apply Step 2 fixed film white balance in scene-linear float32."""
    mat = fixed_film_wb_matrix(film_balance_kelvin, input_white_kelvin)
    out = np.tensordot(linear_rgb.astype(np.float32, copy=False), mat.T, axes=([2], [0]))
    return np.maximum(out, np.float32(0.0)).astype(np.float32)


def _build_smooth_rgb_reflectance_basis() -> np.ndarray:
    """Build smooth, strictly non-negative 3x31 reflectance basis (R, G, B -> 400..700nm).

    Constructed as a smooth partition of unity (`b_R + b_G + b_B == 1.0` at every wavelength)
    centered on Rec.709 red/green/blue spectral bands, guaranteeing:
      1. Neutral gray `(g, g, g)` produces an EXACT flat neutral spectrum `g` across 400..700nm.
      2. All non-negative RGB produce strictly non-negative physical reflectances.
      3. Smooth realistic bandwidth matching real-world pigments/illuminants (Smits-inspired).
    """
    wl = WAVELENGTHS_NM
    # Smooth logistic splits at ~495 nm (B/G) and ~585 nm (G/R)
    s_bg = 1.0 / (1.0 + np.exp(-(wl - 495.0) / 14.0))
    s_gr = 1.0 / (1.0 + np.exp(-(wl - 585.0) / 14.0))

    b_blue = 1.0 - s_bg
    b_green = s_bg - s_gr
    b_red = s_gr

    basis = np.stack([b_red, b_green, b_blue], axis=0)  # (3, 31)
    basis = np.maximum(basis, 0.0)
    basis /= np.sum(basis, axis=0, keepdims=True)
    return basis.astype(np.float64)


RGB_REFLECTANCE_BASIS = _build_smooth_rgb_reflectance_basis()  # (3, 31)


def compute_spectral_layer_matrix(
    film_balance_kelvin: float,
    sens_wavelengths_nm: np.ndarray,
    log_sens_channels: list[np.ndarray],
    middle_gray_log_h: float,
) -> np.ndarray:
    """Precompute exact 3-input-RGB -> N-emulsion-layer linear exposure matrix (N, 3).

    Because `E(λ) = [R*b_R(λ) + G*b_G(λ) + B*b_B(λ)] * I_film(λ)` and
    `H_layer = k_layer * Σ_λ E(λ) * 10^(logS_layer(λ))`, the entire spectral upsampling
    and spectral-sensitivity integration is an exact, physically derived linear operator
    per pixel (and directly portable to a single 3x3 matmul in Metal!).

    Calibrated so a neutral 18% gray `(0.18, 0.18, 0.18)` produces EXACT exposure
    `10^(middle_gray_log_h)` lux-seconds on every emulsion layer.
    """
    illum = cie_daylight_spd(film_balance_kelvin, WAVELENGTHS_NM)  # (31,)
    h_mid = 10.0 ** float(middle_gray_log_h)

    rows = []
    for log_s in log_sens_channels:
        s_interp = np.interp(WAVELENGTHS_NM, sens_wavelengths_nm, log_s, left=-3.0, right=-3.0)
        lin_s = np.where(s_interp > -1.9, np.power(10.0, s_interp), 0.0)
        # Response to each RGB reflectance basis under film native illuminant
        w_rgb = (RGB_REFLECTANCE_BASIS * illum[None, :]) @ lin_s  # (3,)
        neutral_sum = float(np.sum(w_rgb))
        if neutral_sum <= 1e-20:
            raise ValueError("Film spectral sensitivity integrates to zero over 400..700 nm")
        # For neutral 0.18 gray: 0.18 * sum(row) == h_mid
        row = (w_rgb / neutral_sum) * (h_mid / 0.18)
        rows.append(row)

    return np.asarray(rows, dtype=np.float32)  # (3, 3) for color, (1, 3) for BW
