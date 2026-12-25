"""CLI for running the FilmApp Python reference engine on Windows with iPhone DNGs."""

from __future__ import annotations

import argparse
import json
import sys

from .film_stock import list_film_stocks
from .pipeline import DevelopOptions, develop_dng_file


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="FilmApp Phase 1 Python Reference Engine CLI")
    parser.add_argument("dng", nargs="?", help="Path to input Bayer RAW .dng file")
    parser.add_argument("--list-films", action="store_true", help="List available film profiles")
    parser.add_argument("--film", default="kodak_portra_400", help="Film profile ID")
    parser.add_argument("--out", default="captures/out_phase1", help="Output directory")
    parser.add_argument("--delta-stops", type=float, default=0.0, help="Virtual exposure delta_stop")
    parser.add_argument("--shutter", type=float, default=1.0 / 125.0, help="Virtual shutter speed (seconds)")
    parser.add_argument("--scene-kelvin", type=float, default=5500.0, help="Scene illuminant CCT (K)")
    parser.add_argument("--process-mode", default="normal", choices=["pull_1", "normal", "push_1", "push_2", "cross_process"])
    parser.add_argument("--output-mode", default="print", choices=["print", "scan_warm", "scan_cool"])
    parser.add_argument("--bw-grade", type=float, default=2.5, help="B&W paper contrast grade (0..5)")
    parser.add_argument("--lens", default=None, help="Optional lens profile ID (e.g. slr_50_f14)")
    parser.add_argument("--underexposure-k", type=float, default=0.0, help="Raw highlight-protection offset k stops")
    parser.add_argument("--half-size", action="store_true", help="Fast half-resolution demosaic")
    args = parser.parse_args(argv)

    if args.list_films:
        for stock in list_film_stocks():
            print(f"{stock.id:24s} | {stock.display_name:24s} | ISO {int(stock.iso_true):4d} | {stock.process:4s} | {stock.data.get('publication', '')}")
        return 0

    if not args.dng:
        parser.error("Provide an input .dng path or --list-films")

    opts = DevelopOptions(
        film_id=args.film,
        scene_kelvin=args.scene_kelvin,
        delta_stops=args.delta_stops,
        shutter_virtual_s=args.shutter,
        lens_id=args.lens,
        enable_optics=args.lens is not None,
        process_mode=args.process_mode,
        output_mode=args.output_mode,
        bw_contrast_grade=args.bw_grade,
    )
    summary = develop_dng_file(
        args.dng,
        args.out,
        opts,
        underexposure_k_stops=args.underexposure_k,
        half_size=args.half_size,
    )
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
