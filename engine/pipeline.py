"""Full 8-stage linear physical film pipeline orchestrator + Metal Golden Reference exporter."""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

import numpy as np

from .emulsion import apply_film_grain_density, apply_halation_exposure, expose_and_develop_density
from .exposure import apply_exposure_reciprocity_and_multi, apply_fixed_film_white_balance
from .film_stock import FilmStock, load_film_stock
from .filters import OpticalFilter, load_optical_filter
from .io_utils import load_dng_linear_srgb, save_jpeg_8bit, save_tiff_16bit_rgb
from .optics import LENS_CATALOG, LensProfile, apply_optics
from .output import render_negative_strip_srgb, render_output_srgb


@dataclass
class DevelopOptions:
    film_id: str = "kodak_portra_400"
    scene_kelvin: float = 5500.0
    delta_stops: float = 0.0
    shutter_virtual_s: float = 1.0 / 125.0
    aperture_virtual: float = 2.8
    focus_distance_m: float = 2.0
    lens_id: str | None = None
    optical_filter_id: str | None = None
    enable_optics: bool = False
    enable_halation: bool = True
    enable_mtf: bool = True
    enable_grain: bool = True
    grain_seed: int = 42
    process_mode: str = "normal"  # pull_1, normal, push_1, push_2, cross_process
    output_mode: str = "print"    # print, scan_warm, scan_cool
    bw_contrast_grade: float = 2.5
    print_exposure_bias: float = 0.0
    back_opened_light_leak_ev: float = 0.0
    gyro_motion_px: tuple[float, float] = (0.0, 0.0)
    extra_exposures: list[tuple[np.ndarray, float, float]] | None = None
    depth_map_m: np.ndarray | None = None


@dataclass
class PipelineResult:
    output_srgb: np.ndarray
    density_rgb: np.ndarray
    negative_strip_srgb: np.ndarray
    film_id: str
    diagnostics: dict[str, Any] = field(default_factory=dict)


def develop_linear_image(
    linear_rgb: np.ndarray,
    options: DevelopOptions,
    stock: FilmStock | None = None,
) -> PipelineResult:
    """Executes all 8 physical stages strictly in linear float32 space per SPEC Section 7."""
    film = stock if stock is not None else load_film_stock(options.film_id)
    lens: LensProfile | None = LENS_CATALOG.get(options.lens_id) if options.lens_id else None
    opt_filter: OpticalFilter | None = (
        load_optical_filter(options.optical_filter_id) if options.optical_filter_id else None
    )
    filter_stops = opt_filter.filter_factor_stops if opt_filter is not None else 0.0

    # Stage 2: Fixed film white balance (NO AWB)
    img = apply_fixed_film_white_balance(linear_rgb, options.scene_kelvin, film.color_balance_kelvin)

    # Stage 3: Physical optics
    img = apply_optics(
        img,
        lens=lens,
        aperture_f=options.aperture_virtual,
        focus_distance_m=options.focus_distance_m,
        depth_map_m=options.depth_map_m,
        gyro_motion_px=options.gyro_motion_px,
        enable_optics=options.enable_optics,
    )

    # Stage 4: Virtual exposure (delta_stop - physical filter attenuation before halation),
    # reciprocity failure, multiple exposure, physical light leak
    exposed = apply_exposure_reciprocity_and_multi(
        img,
        delta_stops=options.delta_stops - filter_stops,
        shutter_virtual_s=options.shutter_virtual_s,
        stock=film,
        extra_exposures=options.extra_exposures,
        back_opened_light_leak_ev=options.back_opened_light_leak_ev,
        light_leak_seed=options.grain_seed + 17,
    )

    # Stage 5: Halation in linear exposure domain
    if options.enable_halation:
        exposed = apply_halation_exposure(exposed, film)

    # Stage 6: Spectral upsampling (with 33-band optical filter transmittance) -> emulsion -> MTF -> H&D -> DIR
    density = expose_and_develop_density(
        exposed,
        stock=film,
        process_mode=options.process_mode,
        apply_mtf=options.enable_mtf,
        optical_filter=opt_filter,
        compensate_scalar_factor=(opt_filter is not None),
    )

    # Stage 7: Physical film grain in density domain (36x24mm frame-scaled)
    density_grained = apply_film_grain_density(
        density,
        stock=film,
        process_mode=options.process_mode,
        seed=options.grain_seed,
        enable_grain=options.enable_grain,
    )

    # Stage 8: Optical print / dual scanner / slide positive + negative strip view
    output_srgb = render_output_srgb(
        density_grained,
        stock=film,
        output_mode=options.output_mode,
        bw_contrast_grade=options.bw_contrast_grade,
        print_exposure_bias=options.print_exposure_bias,
        process_mode=options.process_mode,
    )
    neg_strip = render_negative_strip_srgb(density_grained, film)

    diagnostics = {
        "film_id": film.id,
        "process": film.process,
        "process_mode": options.process_mode,
        "output_mode": options.output_mode,
        "delta_stops": options.delta_stops,
        "optical_filter_id": options.optical_filter_id,
        "shutter_virtual_s": options.shutter_virtual_s,
        "mean_density_rgb": [round(float(x), 4) for x in np.mean(density, axis=(0, 1))],
        "mean_srgb": [round(float(x), 4) for x in np.mean(output_srgb, axis=(0, 1))],
        "shape": list(output_srgb.shape),
    }

    return PipelineResult(
        output_srgb=output_srgb,
        density_rgb=density_grained,
        negative_strip_srgb=neg_strip,
        film_id=film.id,
        diagnostics=diagnostics,
    )


def develop_dng_file(
    dng_path: str | Path,
    output_dir: str | Path,
    options: DevelopOptions,
    underexposure_k_stops: float = 0.0,
    half_size: bool = False,
) -> dict[str, Any]:
    """End-to-end Stage 1 -> Stage 8 from real iPhone Bayer RAW DNG to JPEG + 16-bit TIFF + JSON summary."""
    linear, raw_meta = load_dng_linear_srgb(
        dng_path,
        underexposure_compensation_stops=underexposure_k_stops,
        half_size=half_size,
    )
    res = develop_linear_image(linear, options)

    out_dir = Path(output_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    stem = f"{Path(dng_path).stem}_{options.film_id}_{options.process_mode}_{options.output_mode}"
    jpg_path = save_jpeg_8bit(res.output_srgb, out_dir / f"{stem}.jpg")
    tif_path = save_tiff_16bit_rgb(res.output_srgb, out_dir / f"{stem}.tiff")
    summary = {
        "raw_meta": raw_meta,
        "diagnostics": res.diagnostics,
        "jpeg": str(jpg_path),
        "tiff16": str(tif_path),
    }
    (out_dir / f"{stem}_summary.json").write_text(json.dumps(summary, indent=2), encoding="utf-8")
    return summary


def export_golden_reference(output_path: str | Path) -> dict[str, Any]:
    """Generates deterministic Python reference vectors (grain/spatial-off point pipeline)
    used by the iOS Metal Self-Test screen to verify GPU parity against Python (SPEC Section 10).
    """
    test_colors = [
        ("gray_18", [0.18, 0.18, 0.18]),
        ("shadow_minus2", [0.045, 0.045, 0.045]),
        ("highlight_plus2", [0.72, 0.72, 0.72]),
        ("highlight_plus4", [2.88, 2.88, 2.88]),
        ("skin_light", [0.54, 0.31, 0.22]),
        ("foliage_green", [0.09, 0.22, 0.07]),
        ("sky_blue", [0.12, 0.24, 0.48]),
        ("warm_red", [0.46, 0.08, 0.07]),
    ]
    films = [
        "kodak_portra_400",
        "kodak_gold_200",
        "kodak_trix_400",
        "kodak_ektachrome_e100",
        "cinestill_800t",
    ]
    cases = []

    for film_id in films:
        stock = load_film_stock(film_id)
        for out_mode in ["print", "scan_warm", "scan_cool"]:
            for delta_s in [-2.0, 0.0, 2.0]:
                # Evaluate 1xN strip of test colors without spatial/random effects for exact point-wise GPU check
                strip = np.array([[c[1] for c in test_colors]], dtype=np.float32)
                opts = DevelopOptions(
                    film_id=film_id,
                    delta_stops=delta_s,
                    enable_optics=False,
                    enable_halation=False,
                    enable_mtf=False,
                    enable_grain=False,
                    output_mode=out_mode,
                )
                res = develop_linear_image(strip, opts, stock=stock)
                cases.append({
                    "film_id": film_id,
                    "output_mode": out_mode,
                    "delta_stops": delta_s,
                    "patches": [
                        {
                            "name": test_colors[i][0],
                            "input_linear_rgb": test_colors[i][1],
                            "expected_density_rgb": [round(float(v), 5) for v in res.density_rgb[0, i]],
                            "expected_srgb": [round(float(v), 5) for v in res.output_srgb[0, i]],
                        }
                        for i in range(len(test_colors))
                    ],
                })

    payload = {
        "schema_version": 1,
        "description": "Deterministic Python reference golden vectors for iOS Metal Self-Test verification (SPEC Section 10)",
        "cases": cases,
    }
    p = Path(output_path)
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    return payload
