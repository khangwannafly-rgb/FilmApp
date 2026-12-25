"""Film stock JSON schema, loader, and provenance validator (docs/spec/2-film.md)."""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Mapping, Sequence, Tuple

import numpy as np

VALID_CONFIDENCES = frozenset({"datasheet", "measured", "estimated"})
VALID_PROCESSES = frozenset({"C-41", "E-6", "BW"})
VALID_GRANULARITY_METRICS = frozenset({"RMS_diffuse_48um", "PGI"})

REQUIRED_PARAM_KEYS = (
    "true_iso",
    "color_balance_kelvin",
    "process",
    "exposures_per_roll",
    "characteristic_curves",
    "spectral_sensitivity",
    "spectral_dye_density",
    "base_mask_density",
    "granularity",
    "mtf",
    "reciprocity",
    "halation",
    "dir_coupler_matrix",
    "push_pull",
)


def validate_parameter_block(name: str, block: Any, errors: List[str]) -> None:
    if not isinstance(block, Mapping):
        errors.append(f"Parameter '{name}' must be a JSON object with value/source/confidence")
        return
    if "value" not in block:
        errors.append(f"Parameter '{name}' missing 'value'")
    src = block.get("source")
    if not isinstance(src, Mapping) or not src.get("url"):
        errors.append(f"Parameter '{name}' missing 'source.url'")
    conf = block.get("confidence")
    if conf not in VALID_CONFIDENCES:
        errors.append(f"Parameter '{name}' has invalid confidence '{conf}'")


def validate_film_json(data: Mapping[str, Any]) -> List[str]:
    """Validate film stock JSON against docs/spec/2-film.md requirements."""
    errors: List[str] = []

    profile_id = data.get("profile_id")
    display_name = data.get("display_name")
    if not isinstance(profile_id, str) or not profile_id.strip():
        errors.append("Missing non-empty 'profile_id'")
    if not isinstance(display_name, str) or not display_name.strip():
        errors.append("Missing non-empty 'display_name'")
    if profile_id == display_name:
        errors.append("'display_name' must be separate from 'profile_id'")

    params = data.get("parameters")
    if not isinstance(params, Mapping):
        errors.append("Missing 'parameters' object")
        return errors

    for key in REQUIRED_PARAM_KEYS:
        if key not in params:
            errors.append(f"Missing required parameter '{key}'")
        else:
            validate_parameter_block(key, params[key], errors)

    if errors:
        return errors

    proc = params["process"]["value"]
    if proc not in VALID_PROCESSES:
        errors.append(f"Invalid process '{proc}'")

    gran = params["granularity"]["value"]
    metric = gran.get("metric") if isinstance(gran, Mapping) else None
    if metric not in VALID_GRANULARITY_METRICS:
        errors.append(f"granularity.value.metric must be one of {sorted(VALID_GRANULARITY_METRICS)}, got '{metric}'")

    curves = params["characteristic_curves"]["value"]
    if not isinstance(curves, Mapping) or "log_exposure_lux_s" not in curves:
        errors.append("characteristic_curves missing 'log_exposure_lux_s'")
    else:
        log_h = curves["log_exposure_lux_s"]
        if len(log_h) < 5 or any(log_h[i] >= log_h[i + 1] for i in range(len(log_h) - 1)):
            errors.append("characteristic_curves.log_exposure_lux_s must be strictly increasing (>=5 pts)")
        if proc == "BW":
            if "visual" not in curves or len(curves["visual"]) != len(log_h):
                errors.append("BW film characteristic_curves must provide 'visual' matching log_exposure_lux_s")
        else:
            for ch in ("red", "green", "blue"):
                if ch not in curves or len(curves[ch]) != len(log_h):
                    errors.append(f"Color film characteristic_curves missing/mismatched channel '{ch}'")

    return errors


@dataclass(frozen=True)
class FilmStock:
    """Loaded and validated physical film stock profile."""

    profile_id: str
    display_name: str
    process: str  # "C-41", "E-6", "BW"
    true_iso: float
    color_balance_kelvin: float
    exposures_per_roll: Tuple[int, ...]
    raw_data: Dict[str, Any]

    def param(self, key: str) -> Any:
        return self.raw_data["parameters"][key]["value"]

    def confidence(self, key: str) -> str:
        return self.raw_data["parameters"][key]["confidence"]

    def source(self, key: str) -> Dict[str, Any]:
        return self.raw_data["parameters"][key]["source"]

    @property
    def is_bw(self) -> bool:
        return self.process == "BW"

    @property
    def is_slide(self) -> bool:
        return self.process == "E-6"

    @property
    def is_color_negative(self) -> bool:
        return self.process == "C-41"

    def middle_gray_log_exposure(self) -> float:
        """Reference log10(H in lux-seconds) corresponding to metered 18% middle gray.

        ISO 5800 / ISO 6 speed point: H_m = 0.8 / ISO (lux-s) for 0.10 above Dmin (B&W)
        or standard camera-meter middle gray H_mid ≈ 10 / ISO (lux-s, ~3.6 stops above
        speed point, i.e., Zone V = 0.18 reflectance -> H_mid = 10 / ISO lux-s,
        log10(H_mid) = log10(10 / ISO) = 1.0 - log10(ISO) when using Kodak's lux-s scale;
        each stock JSON may also specify `middle_gray_log_h` directly calibrated to its
        published characteristic curve axis).
        """
        curves = self.param("characteristic_curves")
        if "middle_gray_log_h" in curves and curves["middle_gray_log_h"] is not None:
            return float(curves["middle_gray_log_h"])
        return float(np.log10(10.0 / self.true_iso))

    def middle_gray_reference_density(self) -> Dict[str, float]:
        """Expected film density at correctly exposed 18% gray directly from the H-D curve."""
        curves = self.param("characteristic_curves")
        log_h = np.asarray(curves["log_exposure_lux_s"], dtype=np.float64)
        h_mid = self.middle_gray_log_exposure()
        if self.is_bw:
            d_vis = float(np.interp(h_mid, log_h, np.asarray(curves["visual"], dtype=np.float64)))
            return {"visual": d_vis}
        return {
            ch: float(np.interp(h_mid, log_h, np.asarray(curves[ch], dtype=np.float64)))
            for ch in ("red", "green", "blue")
        }

    def rms_granularity_equivalent(self) -> float:
        """Return diffuse RMS granularity (x1000 at 48um aperture) for physical noise scaling.

        Maintains strict distinction between RMS and Kodak Print Grain Index (PGI):
        - If metric == 'RMS_diffuse_48um', returns the exact RMS value.
        - If metric == 'PGI', uses the explicit conversion recorded in the JSON
          (tagged estimated if derived from PGI).
        """
        gran = self.param("granularity")
        if gran["metric"] == "RMS_diffuse_48um":
            return float(gran["rms_value"])
        return float(gran["estimated_rms_equivalent"])


def load_film_stock(path: str | Path) -> FilmStock:
    p = Path(path)
    data = json.loads(p.read_text(encoding="utf-8"))
    errors = validate_film_json(data)
    if errors:
        raise ValueError(f"Invalid film stock JSON '{p}': " + "; ".join(errors))

    params = data["parameters"]
    return FilmStock(
        profile_id=data["profile_id"],
        display_name=data["display_name"],
        process=params["process"]["value"],
        true_iso=float(params["true_iso"]["value"]),
        color_balance_kelvin=float(params["color_balance_kelvin"]["value"]),
        exposures_per_roll=tuple(int(x) for x in params["exposures_per_roll"]["value"]),
        raw_data=data,
    )


def list_batch1_stocks(films_dir: str | Path) -> List[Path]:
    d = Path(films_dir)
    return sorted(d.glob("*.json"))
