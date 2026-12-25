"""CLI for Phase 1 Python reference engine (develops Phase-0 DNGs or synthetic charts; no UI)."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Optional

import numpy as np

from .emulsion import EmulsionConfig
from .exposure import MeterReading, VirtualCameraSettings, compute_ev100
from .film_stock import load_film_stock
from .io_utils import (
    load_dng_scene_linear,
    make_synthetic_color_chart_frame,
    make_synthetic_step_wedge_frame,
    write_jpeg_srgb,
    write_tiff_16bit_rgb,
)
from .optics import OpticsConfig
from .output import OutputConfig
from .pipeline import develop_single_frame


def main(argv: Optional[list[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="FilmApp Phase 1 Python reference engine CLI")
    parser.add_argument("--film", required=True, help="Path to film JSON (e.g. films/kodak_portra_400.json)")
    parser.add_argument("--dng", help="Path to input .dng file (omit to use --synthetic)")
    parser.add_argument("--metadata", help="Optional Phase-0 metadata.json path")
    parser.add_argument("--synthetic", choices=["chart", "wedge"], default=None, help="Generate synthetic scene-linear chart")
    parser.add_argument("--out-dir", required=True, help="Output directory for 16-bit TIFF, JPEG, and summary JSON")
    parser.add_argument("--output-mode", choices=["print", "scan_neutral", "scan_warm", "scan_cool"], default="print")
    parser.add_argument("--push-pull", choices=["pull_1", "normal", "push_1", "push_2"], default="normal")
    parser.add_argument("--bw-grade", type=float, default=2.5, help="B&W paper contrast grade (0..5)")
    parser.add_argument("--delta-stops", type=float, default=0.0, help="Override virtual exposure delta in stops")
    parser.add_argument("--no-grain", action="store_true", help="Disable density-domain grain")
    parser.add_argument("--no-halation", action="store_true", help="Disable exposure-domain halation")
    parser.add_argument("--optics", action="store_true", help="Enable lens optics (vignette/bloom)")
    parser.add_argument("--seed", type=int, default=42, help="Deterministic grain RNG seed")
    args = parser.parse_args(argv)

    film = load_film_stock(args.film)
    if args.dng:
        frame = load_dng_scene_linear(args.dng, metadata_json_path=args.metadata)
        stem = Path(args.dng).stem
    elif args.synthetic == "wedge":
        frame = make_synthetic_step_wedge_frame()
        stem = "synthetic_wedge"
    else:
        frame = make_synthetic_color_chart_frame()
        stem = "synthetic_chart"

    meter = MeterReading(
        aperture_f=frame.aperture_f or 1.5,
        shutter_seconds=frame.shutter_seconds or (1.0 / 125.0),
        iso=frame.iso or 100.0,
        capture_underexposure_stops=frame.capture_underexposure_stops,
    )
    ev100 = compute_ev100(meter.aperture_f, meter.shutter_seconds, meter.iso)
    v_ap = 2.8
    # Solve virtual shutter for exact requested delta_stops
    v_ev = ev100 + float(np.log2(film.true_iso / 100.0)) - args.delta_stops
    v_shutter = (v_ap * v_ap) / (2.0 ** v_ev)
    virtual = VirtualCameraSettings(aperture_f=v_ap, shutter_seconds=v_shutter, iso_dial=film.true_iso)

    optics_cfg = OpticsConfig(
        enabled=args.optics,
        vignetting_strength=0.22 if args.optics else 0.0,
        bloom_strength=0.15 if args.optics else 0.0,
    )
    emulsion_cfg = EmulsionConfig(
        push_pull=args.push_pull,
        enable_halation=not args.no_halation,
        enable_grain=not args.no_grain,
        grain_seed=args.seed,
    )
    output_cfg = OutputConfig(mode=args.output_mode, bw_paper_grade=args.bw_grade)

    res = develop_single_frame(
        frame=frame,
        film=film,
        meter=meter,
        virtual=virtual,
        optics=optics_cfg,
        emulsion_cfg=emulsion_cfg,
        output_cfg=output_cfg,
    )

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    tag = f"{stem}_{film.profile_id}_{args.push_pull}_{args.output_mode}"
    tiff_path = out_dir / f"{tag}.tiff"
    jpg_path = out_dir / f"{tag}.jpg"
    summary_path = out_dir / f"{tag}_summary.json"

    write_tiff_16bit_rgb(tiff_path, res.output_srgb)
    write_jpeg_srgb(jpg_path, res.output_srgb)

    mean_d = [round(float(x), 4) for x in np.mean(res.density_clean, axis=(0, 1))]
    summary = {
        "film_profile_id": film.profile_id,
        "display_name": film.display_name,
        "input_source": frame.source_path or stem,
        "is_synthetic": frame.is_synthetic,
        "dimensions": [frame.width, frame.height],
        "ev100": round(res.ev100_list[0], 4),
        "delta_stops": round(res.delta_stops_list[0], 4),
        "reciprocity_factor": round(res.reciprocity_factors[0], 4),
        "mean_density_clean": mean_d,
        "tiff_path": str(tiff_path),
        "jpeg_path": str(jpg_path),
    }
    summary_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
