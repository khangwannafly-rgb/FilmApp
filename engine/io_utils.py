"""Stage 1: Bayer RAW DNG loading (linear, scene-referred) and 8-bit JPEG / 16-bit TIFF output."""

from __future__ import annotations

import struct
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image

try:
    import rawpy
except ImportError:  # pragma: no cover
    rawpy = None


def load_dng_linear_srgb(
    dng_path: str | Path,
    underexposure_compensation_stops: float = 0.0,
    half_size: bool = False,
) -> tuple[np.ndarray, dict[str, Any]]:
    """Stage 1: Demosaic Bayer RAW DNG to linear scene-referred float32 RGB (0..inf).

    - Disables auto-brightness, gamma, and highlight clipping recovery artifacts.
    - Applies 2^k compensation if sensor captured k stops darker to preserve highlights (SPEC Section 7).
    """
    if rawpy is None:
        raise RuntimeError("rawpy is required to read DNG files.")

    path = Path(dng_path)
    with rawpy.imread(str(path)) as raw:
        rgb16 = raw.postprocess(
            demosaic_algorithm=rawpy.DemosaicAlgorithm.AHD,
            half_size=half_size,
            use_camera_wb=True,
            use_auto_wb=False,
            no_auto_bright=True,
            no_auto_scale=False,
            output_color=rawpy.ColorSpace.sRGB,
            output_bps=16,
            gamma=(1.0, 1.0),  # Strictly linear
            bright=1.0,
            highlight_mode=rawpy.HighlightMode.Clip,
        )
        meta = {
            "path": str(path),
            "raw_type": str(raw.raw_type),
            "sizes": (int(rgb16.shape[1]), int(rgb16.shape[0])),
            "camera_wb": [float(x) for x in raw.camera_whitebalance],
            "daylight_wb": [float(x) for x in raw.daylight_whitebalance],
            "black_level_per_channel": [int(x) for x in raw.black_level_per_channel],
            "white_level": int(raw.white_level),
        }

    linear = rgb16.astype(np.float32) / 65535.0
    if underexposure_compensation_stops != 0.0:
        linear = linear * np.float32(2.0 ** underexposure_compensation_stops)
    return linear, meta


def merge_bracket_bayer_dngs(
    dng_paths: list[str | Path],
    ev_offsets: list[float],
    half_size: bool = False,
) -> np.ndarray:
    """Linear exposure fusion of bracketed Bayer RAW DNGs into high-dynamic-range linear float32 scene RGB."""
    if len(dng_paths) != len(ev_offsets) or not dng_paths:
        raise ValueError("dng_paths and ev_offsets must be non-empty and equal length")

    acc_num = None
    acc_den = None
    for path, ev in zip(dng_paths, ev_offsets):
        img, _ = load_dng_linear_srgb(path, half_size=half_size)
        # Normalize each frame back to 0 EV linear radiance
        scale = np.float32(2.0 ** (-ev))
        radiance = img * scale
        # Weight peaks around mid-range sensor values [0.05..0.85], avoiding noise floor and clipping
        lum = np.max(img, axis=-1, keepdims=True)
        w = np.exp(-0.5 * ((lum - 0.45) / 0.28) ** 2).astype(np.float32)
        w = np.where(lum >= 0.96, np.float32(1e-4), w)
        w = np.where(lum <= 0.005, np.float32(1e-3), w)
        if acc_num is None:
            acc_num = radiance * w
            acc_den = w
        else:
            acc_num += radiance * w
            acc_den += w
    return (acc_num / np.maximum(acc_den, 1e-6)).astype(np.float32)


def save_jpeg_8bit(srgb_float: np.ndarray, output_path: str | Path, quality: int = 94) -> Path:
    out = Path(output_path)
    out.parent.mkdir(parents=True, exist_ok=True)
    arr8 = np.clip(np.round(srgb_float * 255.0), 0, 255).astype(np.uint8)
    Image.fromarray(arr8, mode="RGB").save(out, format="JPEG", quality=quality, subsampling=0)
    return out


def save_tiff_16bit_rgb(srgb_float: np.ndarray, output_path: str | Path) -> Path:
    """Writes a standard uncompressed 16-bit/channel RGB TIFF (no external tifffile dependency)."""
    out = Path(output_path)
    out.parent.mkdir(parents=True, exist_ok=True)
    arr16 = np.clip(np.round(srgb_float * 65535.0), 0, 65535).astype("<u2")
    if arr16.ndim != 3 or arr16.shape[2] != 3:
        raise ValueError("Expected (H, W, 3) RGB float image")
    height, width, _ = arr16.shape
    pixel_bytes = arr16.tobytes()

    # Minimal Baseline RGB 16-bit Little-Endian TIFF (12 IFD tags)
    header_size = 8
    num_tags = 12
    ifd_offset = header_size
    ifd_size = 2 + num_tags * 12 + 4
    bps_offset = ifd_offset + ifd_size          # 3 x uint16 = 6 bytes
    xres_offset = bps_offset + 6                # 2 x uint32 = 8 bytes
    yres_offset = xres_offset + 8               # 2 x uint32 = 8 bytes
    pixel_offset = yres_offset + 8

    def tag(code: int, typ: int, count: int, value: int) -> bytes:
        return struct.pack("<HHII", code, typ, count, value)

    ifd_entries = b"".join([
        tag(256, 4, 1, width),                  # ImageWidth
        tag(257, 4, 1, height),                 # ImageLength
        tag(258, 3, 3, bps_offset),             # BitsPerSample = (16, 16, 16)
        tag(259, 3, 1, 1),                      # Compression = None
        tag(262, 3, 1, 2),                      # PhotometricInterpretation = RGB
        tag(273, 4, 1, pixel_offset),           # StripOffsets
        tag(277, 3, 1, 3),                      # SamplesPerPixel = 3
        tag(278, 4, 1, height),                 # RowsPerStrip
        tag(279, 4, 1, len(pixel_bytes)),       # StripByteCounts
        tag(282, 5, 1, xres_offset),            # XResolution
        tag(283, 5, 1, yres_offset),            # YResolution
        tag(296, 3, 1, 2),                      # ResolutionUnit = inch
    ])

    tiff_header = struct.pack("<2sHI", b"II", 42, ifd_offset)
    ifd = struct.pack("<H", num_tags) + ifd_entries + struct.pack("<I", 0)
    extra = (
        struct.pack("<HHH", 16, 16, 16)
        + struct.pack("<II", 300, 1)
        + struct.pack("<II", 300, 1)
    )

    with out.open("wb") as f:
        f.write(tiff_header)
        f.write(ifd)
        f.write(extra)
        f.write(pixel_bytes)
    return out


def make_gray_card_image(height: int = 128, width: int = 192, reflectance: float = 0.18) -> np.ndarray:
    """Linear scene-referred uniform 18% gray card."""
    return np.full((height, width, 3), reflectance, dtype=np.float32)


def make_colorchecker_24_linear() -> np.ndarray:
    """Standard Macbeth ColorChecker 24 patches (linear sRGB D65 reference reflectances, 4x6 grid)."""
    # BabelColor/X-Rite published sRGB D65 approximate 8-bit targets converted accurately to linear sRGB
    srgb8 = np.array([
        [115, 82, 68], [194, 150, 130], [98, 122, 157], [87, 108, 67], [133, 128, 177], [103, 189, 170],
        [214, 126, 44], [80, 91, 166], [193, 90, 99], [94, 60, 108], [157, 188, 64], [224, 163, 46],
        [56, 61, 150], [70, 148, 73], [175, 54, 60], [231, 199, 31], [187, 86, 149], [8, 133, 161],
        [243, 243, 242], [200, 200, 200], [160, 160, 160], [122, 122, 121], [85, 85, 85], [52, 52, 52],
    ], dtype=np.float32) / 255.0
    linear = np.where(srgb8 <= 0.04045, srgb8 / 12.92, ((srgb8 + 0.055) / 1.055) ** 2.4)
    return linear.reshape(4, 6, 3).astype(np.float32)
