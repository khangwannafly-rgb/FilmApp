"""Physical screw-in optical lens filters (33-band spectral transmittance T(lambda), 380..700nm).

Data-driven: loads JSON files from filters/*.json. Adding a filter needs zero code.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import numpy as np

FILTERS_DIR = Path(__file__).resolve().parent.parent / "filters"


@dataclass(frozen=True)
class OpticalFilter:
    id: str
    code: str
    display_name: str
    category: str  # "conversion", "nd", "bw_contrast"
    filter_factor_stops: float
    mired_shift: float
    swatch_hex: str
    description_vi: str
    description_en: str
    source: str
    confidence: str
    wavelengths_nm: tuple[float, ...]
    transmittance: tuple[float, ...]

    def transmittance_on_grid(self, wl_nm: np.ndarray) -> np.ndarray:
        """Interpolates physical transmittance T(lambda) onto target wavelength grid [0..1]."""
        src_wl = np.asarray(self.wavelengths_nm, dtype=np.float64)
        src_t = np.asarray(self.transmittance, dtype=np.float64)
        return np.clip(np.interp(wl_nm, src_wl, src_t), 0.0, 1.0)


def load_optical_filter(filter_id: str, filters_dir: Path | None = None) -> OpticalFilter:
    """Loads a single optical filter specification by ID."""
    root = filters_dir or FILTERS_DIR
    path = root / f"{filter_id}.json"
    if not path.exists():
        for cand in sorted(root.glob("*.json")):
            data = json.loads(cand.read_text(encoding="utf-8"))
            if data.get("id") == filter_id:
                path = cand
                break
        else:
            raise FileNotFoundError(f"Optical filter '{filter_id}' not found in {root}")
    return _parse_filter_json(json.loads(path.read_text(encoding="utf-8")))


def list_optical_filters(filters_dir: Path | None = None) -> list[OpticalFilter]:
    """Lists all available physical optical filters from filters/*.json."""
    root = filters_dir or FILTERS_DIR
    if not root.exists():
        return []
    items: list[OpticalFilter] = []
    for path in sorted(root.glob("*.json")):
        items.append(_parse_filter_json(json.loads(path.read_text(encoding="utf-8"))))
    return items


def _parse_filter_json(data: dict[str, Any]) -> OpticalFilter:
    spec = data["spectral_transmittance"]
    return OpticalFilter(
        id=str(data["id"]),
        code=str(data["code"]),
        display_name=str(data["display_name"]),
        category=str(data["category"]),
        filter_factor_stops=float(data["filter_factor_stops"]),
        mired_shift=float(data.get("mired_shift", 0.0)),
        swatch_hex=str(data.get("swatch_hex", "#888888")),
        description_vi=str(data.get("description_vi", "")),
        description_en=str(data.get("description_en", "")),
        source=str(data.get("source", "")),
        confidence=str(spec.get("confidence", "estimated")),
        wavelengths_nm=tuple(float(v) for v in spec["wavelengths_nm"]),
        transmittance=tuple(float(v) for v in spec["transmittance"]),
    )
