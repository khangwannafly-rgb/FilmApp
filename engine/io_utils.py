"""DNG/RAW loading, synthetic RAW test generators, and 16-bit TIFF / JPEG export."""

from __future__ import annotations

import json
import struct
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, Optional, Tuple

import numpy as np
from PIL import Image


@dataclass
class LoadedRawFrame:
    """Scene-linear float32 RGB image (H, W, 3) in Rec.709/sRGB primaries (D65 reference).

    A correctly metered 18% middle gray card maps to linear value 0.18 across RGB
    under D65 illumination (prior to Step 2 film-balance adaptation and Step 4 delta).
    """

    linear_rgb: np.ndarray  # float32, shape (H, W, 3), unbounded >= 0
    width: int
    height: int
    is_synthetic: bool
    source_path: Optional[str]
    aperture_f: Optional[float] = None
    shutter_seconds: Optional[float] = None
    iso: Optional[float] = None
    capture_underexposure_stops: float = 0.0
    focal_length_mm_35mm_eq: float = 50.0
    metadata: Dict[str, Any] = None  # type: ignore[assignment]

    def __post_init__(self) -> None:
        if self.metadata is None:
            self.metadata = {}


def load_dng_scene_linear(
    dng_path: str | Path,
    metadata_json_path: Optional[str | Path] = None,
    exposure_anchor_linear: float = 0.18,
) -> LoadedRawFrame:
    """Step 1: Demosaic a DNG file (Bayer RAW or ProRAW) to scene-linear float32 RGB.

    Critically:
    - Uses fixed daylight calibration (`daylight_whitebalance`) rather than camera AWB
      (`use_camera_wb=False`, `use_auto_wb=False`) so Step 2 owns film balance strictly.
    - Disables auto-brightening (`no_auto_bright=True`) and tone curves (`gamma=(1, 1)`).
    - Reads Phase-0 sidecar `metadata.json` when available for exact meter Nd, td, ISOd.
    """
    import rawpy  # lazy import (MIT wrapper over LGPL/CDDL LibRaw)

    p = Path(dng_path)
    meta: Dict[str, Any] = {}
    if metadata_json_path is None:
        candidate = p.parent / "metadata.json"
        if candidate.is_file():
            metadata_json_path = candidate
    if metadata_json_path is not None and Path(metadata_json_path).is_file():
        meta = json.loads(Path(metadata_json_path).read_text(encoding="utf-8"))

    with rawpy.imread(str(p)) as raw:
        daylight_wb = tuple(float(x) for x in raw.daylight_whitebalance)
        if not any(x > 0 for x in daylight_wb):
            daylight_wb = (1.0, 1.0, 1.0, 1.0)

        rgb16 = raw.postprocess(
            demosaic_algorithm=rawpy.DemosaicAlgorithm.AHD,
            half_size=False,
            use_camera_wb=False,
            use_auto_wb=False,
            user_wb=daylight_wb,
            output_color=rawpy.ColorSpace.sRGB,
            output_bps=16,
            no_auto_bright=True,
            gamma=(1.0, 1.0),
            bright=1.0,
            highlight_mode=rawpy.HighlightMode.Clip,
        )

    # Convert uint16 linear [0..65535] -> float32 scene-linear where sensor clip = 1.0
    # Note: In standard camera metering, sensor saturation sits ~2.47 stops above 18% gray
    # (0.18 * 2^2.47 ≈ 1.0), so linear sensor fraction [0..1] already places nominal metered
    # 18% gray near 0.18 (with exact capture_underexposure_stops k compensated in Step 4).
    linear_rgb = (rgb16.astype(np.float32) / np.float32(65535.0)) * np.float32(exposure_anchor_linear / 0.18)

    aperture = meta.get("aperture")
    shutter = meta.get("meterExposureDurationSeconds")
    iso = meta.get("meterISO")
    under_k = max(0.0, -float(meta.get("requestedEVBias", 0.0)))

    # If a specific frame entry exists in metadata.json, prefer its exact shutter/ISO
    for fr in meta.get("frames", []):
        if fr.get("filename") == p.name:
            if fr.get("actualAperture") or fr.get("aperture"):
                aperture = fr.get("aperture", aperture)
            if fr.get("actualExposureDurationSeconds"):
                shutter = fr["actualExposureDurationSeconds"]
            if fr.get("actualISO"):
                iso = fr["actualISO"]
            break

    cam_choice = str(meta.get("cameraChoice", "wide"))
    focal_map = {"ultrawide": 13.0, "wide": 26.0, "lidar_wide": 26.0, "telephoto": 77.0}
    focal_eq = focal_map.get(cam_choice, 26.0)

    h, w, _ = linear_rgb.shape
    return LoadedRawFrame(
        linear_rgb=linear_rgb,
        width=w,
        height=h,
        is_synthetic=False,
        source_path=str(p),
        aperture_f=float(aperture) if aperture else None,
        shutter_seconds=float(shutter) if shutter else None,
        iso=float(iso) if iso else None,
        capture_underexposure_stops=under_k,
        focal_length_mm_35mm_eq=focal_eq,
        metadata=meta,
    )


def make_synthetic_uniform_frame(
    width: int,
    height: int,
    linear_rgb_value: Tuple[float, float, float] = (0.18, 0.18, 0.18),
    aperture_f: float = 1.5,
    shutter_seconds: float = 1.0 / 125.0,
    iso: float = 100.0,
    focal_length_mm_35mm_eq: float = 50.0,
    capture_underexposure_stops: float = 0.0,
) -> LoadedRawFrame:
    """Create a synthetic scene-linear frame (e.g., 18% gray card or color patch)."""
    arr = np.empty((height, width, 3), dtype=np.float32)
    arr[..., 0] = linear_rgb_value[0]
    arr[..., 1] = linear_rgb_value[1]
    arr[..., 2] = linear_rgb_value[2]
    return LoadedRawFrame(
        linear_rgb=arr,
        width=width,
        height=height,
        is_synthetic=True,
        source_path=None,
        aperture_f=aperture_f,
        shutter_seconds=shutter_seconds,
        iso=iso,
        capture_underexposure_stops=capture_underexposure_stops,
        focal_length_mm_35mm_eq=focal_length_mm_35mm_eq,
        metadata={"synthetic": True},
    )


def make_synthetic_step_wedge_frame(
    width: int = 360,
    height: int = 240,
    stops: Tuple[float, ...] = (-3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0),
    base_gray: float = 0.18,
    focal_length_mm_35mm_eq: float = 50.0,
) -> LoadedRawFrame:
    """Create a horizontal exposure step wedge centered on 18% gray (0 stop)."""
    arr = np.zeros((height, width, 3), dtype=np.float32)
    n = len(stops)
    for idx, ev in enumerate(stops):
        x0 = (idx * width) // n
        x1 = ((idx + 1) * width) // n
        val = np.float32(base_gray * (2.0 ** ev))
        arr[:, x0:x1, :] = val
    return LoadedRawFrame(
        linear_rgb=arr,
        width=width,
        height=height,
        is_synthetic=True,
        source_path=None,
        aperture_f=1.5,
        shutter_seconds=1.0 / 125.0,
        iso=100.0,
        focal_length_mm_35mm_eq=focal_length_mm_35mm_eq,
        metadata={"synthetic": True, "stops": list(stops)},
    )


def make_synthetic_color_chart_frame(
    width: int = 360,
    height: int = 240,
    focal_length_mm_35mm_eq: float = 50.0,
) -> LoadedRawFrame:
    """Create a simple synthetic scene with skin/sky/foliage/gray/specular patches."""
    arr = np.full((height, width, 3), 0.18, dtype=np.float32)
    patches = [
        # (row, col, (R, G, B) scene-linear reflectance)
        (0, 0, (0.45, 0.27, 0.19)),  # light skin
        (0, 1, (0.14, 0.08, 0.05)),  # dark skin
        (0, 2, (0.12, 0.22, 0.38)),  # blue sky
        (0, 3, (0.10, 0.18, 0.07)),  # foliage
        (1, 0, (0.48, 0.06, 0.05)),  # red
        (1, 1, (0.07, 0.34, 0.09)),  # green
        (1, 2, (0.04, 0.07, 0.34)),  # blue
        (1, 3, (0.68, 0.56, 0.06)),  # yellow
        (2, 0, (0.03, 0.03, 0.03)),  # deep shadow
        (2, 1, (0.18, 0.18, 0.18)),  # 18% middle gray
        (2, 2, (0.90, 0.90, 0.90)),  # diffuse white
        (2, 3, (4.50, 4.20, 3.80)),  # bright specular highlight (+4.5 stops)
    ]
    rows, cols = 3, 4
    rh, cw = height // rows, width // cols
    for r, c, rgb in patches:
        arr[r * rh : (r + 1) * rh, c * cw : (c + 1) * cw, 0] = rgb[0]
        arr[r * rh : (r + 1) * rh, c * cw : (c + 1) * cw, 1] = rgb[1]
        arr[r * rh : (r + 1) * rh, c * cw : (c + 1) * cw, 2] = rgb[2]
    return LoadedRawFrame(
        linear_rgb=arr,
        width=width,
        height=height,
        is_synthetic=True,
        source_path=None,
        aperture_f=1.5,
        shutter_seconds=1.0 / 125.0,
        iso=100.0,
        focal_length_mm_35mm_eq=focal_length_mm_35mm_eq,
        metadata={"synthetic": True, "chart": "12-patch"},
    )


def write_tiff_16bit_rgb(path: str | Path, rgb_01: np.ndarray) -> None:
    """Write an uncompressed Baseline TIFF 6.0 16-bit/channel RGB file (little-endian).

    Zero external dependencies; supports exact 16-bit RGB output required by docs/spec/2-film.md.
    """
    arr = np.asarray(rgb_01, dtype=np.float32)
    if arr.ndim == 2:
        arr = np.stack([arr, arr, arr], axis=-1)
    if arr.ndim != 3 or arr.shape[2] != 3:
        raise ValueError(f"Expected (H, W, 3) RGB array, got {arr.shape}")

    u16 = np.clip(np.rint(arr * 65535.0), 0, 65535).astype("<u2")
    height, width, _ = u16.shape
    pixel_bytes = u16.tobytes()

    # Header (8 bytes) + IFD (2 + 10*12 + 4 = 126 bytes) + BitsPerSample extra (6 bytes) -> data at 140
    ifd_offset = 8
    num_entries = 10
    bits_offset = ifd_offset + 2 + num_entries * 12 + 4
    data_offset = bits_offset + 6

    entries = [
        (256, 4, 1, width),            # ImageWidth (LONG)
        (257, 4, 1, height),           # ImageLength (LONG)
        (258, 3, 3, bits_offset),      # BitsPerSample (3x SHORT -> offset)
        (259, 3, 1, 1),                # Compression = 1 (None)
        (262, 3, 1, 2),                # PhotometricInterpretation = 2 (RGB)
        (273, 4, 1, data_offset),      # StripOffsets
        (277, 3, 1, 3),                # SamplesPerPixel = 3
        (278, 4, 1, height),           # RowsPerStrip = height
        (279, 4, 1, len(pixel_bytes)), # StripByteCounts
        (284, 3, 1, 1),                # PlanarConfiguration = 1 (Chunky)
    ]

    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    with p.open("wb") as f:
        f.write(struct.pack("<2sHI", b"II", 42, ifd_offset))
        f.write(struct.pack("<H", num_entries))
        for tag, typ, count, val in entries:
            f.write(struct.pack("<HHII", tag, typ, count, val))
        f.write(struct.pack("<I", 0))  # Next IFD offset = 0
        f.write(struct.pack("<3H", 16, 16, 16))
        f.write(pixel_bytes)


def read_tiff_16bit_rgb(path: str | Path) -> np.ndarray:
    """Read back a 16-bit uncompressed RGB TIFF written by `write_tiff_16bit_rgb`."""
    raw = Path(path).read_bytes()
    endian, magic, ifd_off = struct.unpack_from("<2sHI", raw, 0)
    if endian != b"II" or magic != 42:
        raise ValueError("Unsupported TIFF header")
    (n_entries,) = struct.unpack_from("<H", raw, ifd_off)
    tags: Dict[int, Tuple[int, int, int]] = {}
    pos = ifd_off + 2
    for _ in range(n_entries):
        tag, typ, count, val = struct.unpack_from("<HHII", raw, pos)
        tags[tag] = (typ, count, val)
        pos += 12
    width = tags[256][2]
    height = tags[257][2]
    data_offset = tags[273][2]
    byte_count = tags[279][2]
    arr = np.frombuffer(raw, dtype="<u2", count=width * height * 3, offset=data_offset)
    if arr.nbytes != byte_count:
        raise ValueError("TIFF byte count mismatch")
    return arr.reshape((height, width, 3)).astype(np.float32) / np.float32(65535.0)


def linear_to_srgb(x: np.ndarray) -> np.ndarray:
    """Exact IEC 61966-2-1 sRGB OETF on [0, 1] linear float32."""
    c = np.clip(x.astype(np.float32, copy=False), 0.0, 1.0)
    return np.where(c <= 0.0031308, 12.92 * c, 1.055 * np.power(c, 1.0 / 2.4) - 0.055).astype(np.float32)


def write_jpeg_srgb(path: str | Path, srgb_01: np.ndarray, quality: int = 94) -> None:
    """Write 8-bit sRGB JPEG from [0, 1] sRGB float32 array."""
    arr = np.asarray(srgb_01, dtype=np.float32)
    if arr.ndim == 2:
        arr = np.stack([arr, arr, arr], axis=-1)
    u8 = np.clip(np.rint(arr * 255.0), 0, 255).astype(np.uint8)
    p = Path(path)
    p.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(u8, mode="RGB").save(p, format="JPEG", quality=quality, subsampling=0)
