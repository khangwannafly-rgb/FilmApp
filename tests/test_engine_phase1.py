"""Phase 1 acceptance and unit test suite (docs/spec/2-film.md & docs/spec/3-engine.md)."""

from __future__ import annotations

import copy
import json
import math
import tempfile
import unittest
from pathlib import Path

import numpy as np

from engine.cli import main as cli_main
from engine.emulsion import EmulsionConfig
from engine.exposure import (
    MeterReading,
    VirtualCameraSettings,
    compute_delta_stops,
    compute_ev100,
    compute_iso_dial_exposure_shift,
    metered_shutter_for_iso_dial,
    reciprocity_effective_time,
)
from engine.film_stock import FilmStock, load_film_stock, validate_film_json
from engine.io_utils import (
    make_synthetic_color_chart_frame,
    make_synthetic_step_wedge_frame,
    make_synthetic_uniform_frame,
    read_tiff_16bit_rgb,
    write_tiff_16bit_rgb,
)
from engine.optics import OpticsConfig
from engine.output import OutputConfig
from engine.pipeline import ExposureFrameInput, develop_exposures, develop_single_frame
from engine.spectral import apply_fixed_film_white_balance

ROOT = Path(__file__).resolve().parent.parent
FILMS_DIR = ROOT / "films"

BATCH1_FILES = [
    FILMS_DIR / "kodak_portra_400.json",
    FILMS_DIR / "kodak_gold_200.json",
    FILMS_DIR / "kodak_trix_400.json",
]


def make_synthetic_slide_stock() -> FilmStock:
    """Synthetic E-6 slide stock solely to test slide highlight-clipping & print-skip path."""
    portra = json.loads((FILMS_DIR / "kodak_portra_400.json").read_text(encoding="utf-8"))
    slide = copy.deepcopy(portra)
    slide["profile_id"] = "synthetic_e6_slide_100"
    slide["display_name"] = "Synthetic E-6 100 (Test Only)"
    p = slide["parameters"]
    p["true_iso"]["value"] = 100
    p["process"]["value"] = "E-6"
    # Classic steep reversal E-6 H-D curve: Dmax ~3.3 in shadows, mid gray ~1.0, clips to Dmin ~0.12 by +2.5 stops
    log_h = [-3.0, -2.5, -2.0, -1.6, -1.3, -1.0, -0.7, -0.4, -0.1, 0.2, 0.5]
    d_rev = [3.35, 3.25, 2.85, 2.10, 1.45, 0.95, 0.50, 0.22, 0.13, 0.12, 0.12]
    p["characteristic_curves"]["value"] = {
        "densitometry": "Status A (synthetic test)",
        "middle_gray_log_h": -1.0,
        "log_exposure_lux_s": log_h,
        "red": d_rev,
        "green": d_rev,
        "blue": d_rev,
    }
    p["base_mask_density"]["value"] = {"red": 0.12, "green": 0.12, "blue": 0.12}
    p["dir_coupler_matrix"]["value"]["matrix_3x3"] = [[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]]
    return FilmStock(
        profile_id=slide["profile_id"],
        display_name=slide["display_name"],
        process="E-6",
        true_iso=100.0,
        color_balance_kelvin=5500.0,
        exposures_per_roll=(36,),
        raw_data=slide,
    )


class TestFilmStockProvenance(unittest.TestCase):
    def test_batch1_jsons_pass_schema_and_provenance(self):
        for fp in BATCH1_FILES:
            data = json.loads(fp.read_text(encoding="utf-8"))
            errors = validate_film_json(data)
            self.assertEqual(errors, [], f"{fp.name} failed validation: {errors}")
            stock = load_film_stock(fp)
            self.assertNotEqual(stock.profile_id, stock.display_name)
            # Ensure granularity metric matches Kodak datasheet truth (PGI for Portra/Gold, RMS for Tri-X)
            metric = stock.param("granularity")["metric"]
            if stock.profile_id in ("kodak_portra_400", "kodak_gold_200"):
                self.assertEqual(metric, "PGI")
            else:
                self.assertEqual(metric, "RMS_diffuse_48um")


class TestVirtualExposureMath(unittest.TestCase):
    def test_ev100_and_delta_exact(self):
        # Sunny 16: f/16, 1/125s, ISO 100 -> EV100 = log2(256 * 125) = 14.965784
        ev = compute_ev100(16.0, 1.0 / 125.0, 100.0)
        self.assertAlmostEqual(ev, math.log2(256.0 * 125.0), places=9)

        # Phone meters f/1.5, 1/2000s, ISO 100 -> virtual camera loaded with ISO 400 film
        meter = MeterReading(aperture_f=1.5, shutter_seconds=1.0 / 2000.0, iso=100.0)
        # Equivalent exposure at ISO 400: 2 stops faster shutter or smaller aperture
        t_eq = metered_shutter_for_iso_dial(meter, virtual_aperture_f=4.0, iso_dial=400.0)
        delta_zero = compute_delta_stops(meter, VirtualCameraSettings(4.0, t_eq, iso_dial=400.0), true_film_iso=400.0)
        self.assertAlmostEqual(delta_zero, 0.0, places=9)

    def test_doubling_iso_dial_gives_exact_one_stop_under(self):
        """Acceptance criterion: Doubling the ISO dial and following the meter gives exactly 1 stop under."""
        for true_iso in (200.0, 400.0):
            meter = MeterReading(aperture_f=1.5, shutter_seconds=1.0 / 500.0, iso=50.0)
            iso_dial = 2.0 * true_iso
            recommended_shutter = metered_shutter_for_iso_dial(meter, virtual_aperture_f=2.8, iso_dial=iso_dial)
            virtual = VirtualCameraSettings(aperture_f=2.8, shutter_seconds=recommended_shutter, iso_dial=iso_dial)
            delta = compute_delta_stops(meter, virtual, true_film_iso=true_iso)
            self.assertAlmostEqual(delta, -1.0, places=9)
            self.assertAlmostEqual(compute_iso_dial_exposure_shift(true_iso, iso_dial), -1.0, places=9)

    def test_underexposed_capture_2_to_k_compensation(self):
        """Capturing k stops under meter and multiplying RAW by 2^k reproduces identical film density."""
        stock = load_film_stock(FILMS_DIR / "kodak_portra_400.json")
        # Normal capture (k=0) vs 1.5 stops under capture (k=1.5 -> RAW pixel values divided by 2^1.5)
        k = 1.5
        f_norm = make_synthetic_uniform_frame(32, 32, (0.18, 0.18, 0.18), capture_underexposure_stops=0.0)
        f_under = make_synthetic_uniform_frame(
            32, 32,
            (0.18 / (2.0 ** k), 0.18 / (2.0 ** k), 0.18 / (2.0 ** k)),
            capture_underexposure_stops=k,
        )
        em = EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False)
        r_norm = develop_single_frame(f_norm, stock, emulsion_cfg=em, input_white_kelvin=5500.0)
        r_under = develop_single_frame(f_under, stock, emulsion_cfg=em, input_white_kelvin=5500.0)
        self.assertLess(float(np.max(np.abs(r_norm.density_clean - r_under.density_clean))), 1e-5)

    def test_trix_reciprocity_matches_datasheet_table(self):
        stock = load_film_stock(FILMS_DIR / "kodak_trix_400.json")
        rec = stock.param("reciprocity")
        # 1/100s -> no loss
        self.assertAlmostEqual(reciprocity_effective_time(0.01, rec), 0.01, places=6)
        # 1s -> +1 stop compensation required -> effective time = 0.5s
        self.assertAlmostEqual(reciprocity_effective_time(1.0, rec), 0.5, places=6)
        # 10s -> +2 stops -> effective time = 2.5s
        self.assertAlmostEqual(reciprocity_effective_time(10.0, rec), 2.5, places=6)
        # 100s -> +3 stops -> effective time = 12.5s
        self.assertAlmostEqual(reciprocity_effective_time(100.0, rec), 12.5, places=6)


class TestEngineAcceptance(unittest.TestCase):
    def test_18_percent_gray_matches_datasheet_density_within_0_1(self):
        """Acceptance criterion: Correctly exposed 18% gray matches datasheet density within 0.1."""
        em = EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False)
        gray_frame = make_synthetic_uniform_frame(64, 64, (0.18, 0.18, 0.18))

        for fp in BATCH1_FILES:
            stock = load_film_stock(fp)
            # Test BOTH native 5500K input AND standard D65 (6504K) input
            for input_k in (5500.0, 6504.0):
                res = develop_single_frame(gray_frame, stock, emulsion_cfg=em, input_white_kelvin=input_k)
                ref_d = stock.middle_gray_reference_density()
                if stock.is_bw:
                    sim_d = float(np.mean(res.density_clean[..., 0]))
                    self.assertLess(
                        abs(sim_d - ref_d["visual"]),
                        0.10,
                        f"{stock.profile_id} ({input_k}K): sim={sim_d:.4f} vs ref={ref_d['visual']:.4f}",
                    )
                else:
                    for idx, ch in enumerate(("red", "green", "blue")):
                        sim_d = float(np.mean(res.density_clean[..., idx]))
                        self.assertLess(
                            abs(sim_d - ref_d[ch]),
                            0.10,
                            f"{stock.profile_id} {ch} ({input_k}K): sim={sim_d:.4f} vs ref={ref_d[ch]:.4f}",
                        )
                    # Also verify Kodak Judging Negative Exposures Red Status M table range directly under 5500K
                    if input_k == 5500.0:
                        red_range = stock.param("characteristic_curves")["gray_card_status_m_red_range"]
                        sim_r = float(np.mean(res.density_clean[..., 0]))
                        self.assertGreaterEqual(sim_r, red_range[0] - 0.05)
                        self.assertLessEqual(sim_r, red_range[1] + 0.05)

    def test_exposure_sweep_minus3_to_plus5_negatives_hold_highlights_and_slide_clips_early(self):
        """Acceptance criterion: Sweep -3..+5 stops: negatives hold highlights, slides clip early, following each curve."""
        stops = (-3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0)
        wedge = make_synthetic_step_wedge_frame(width=360, height=40, stops=stops)
        em = EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False)
        n = len(stops)

        for fp in BATCH1_FILES:
            stock = load_film_stock(fp)
            res = develop_single_frame(wedge, stock, emulsion_cfg=em, input_white_kelvin=5500.0)
            step_d = []
            step_out = []
            for i in range(n):
                cx = int((i + 0.5) * wedge.width / n)
                step_d.append(float(np.mean(res.density_clean[:, cx - 4 : cx + 4, 0])))
                step_out.append(float(np.mean(res.output_linear_rgb[:, cx - 4 : cx + 4, :])))

            # Monotonic increasing negative density and positive print brightness across -3..+5 stops
            for i in range(n - 1):
                self.assertGreater(
                    step_d[i + 1],
                    step_d[i],
                    f"{stock.profile_id} negative density must keep increasing at {stops[i+1]:+.0f} stops",
                )
                self.assertGreater(
                    step_out[i + 1],
                    step_out[i],
                    f"{stock.profile_id} print output must retain highlight separation at {stops[i+1]:+.0f} stops",
                )

            # Negative still retains measurable density differentiation between +3 and +5 stops!
            self.assertGreater(step_d[-1] - step_d[-3], 0.15, f"{stock.profile_id} clipped too early in highlights")
            # Mid-gray (0 stop, index 3) renders cleanly near ~0.18 linear reflectance on print
            self.assertAlmostEqual(step_out[3], 0.18, delta=0.05)

        # Synthetic E-6 slide skips printing and clips highlights early (+3..+5 stops collapse to Dmin / white!)
        slide = make_synthetic_slide_stock()
        res_slide = develop_single_frame(wedge, slide, emulsion_cfg=em, input_white_kelvin=5500.0)
        slide_d = []
        slide_out = []
        for i in range(n):
            cx = int((i + 0.5) * wedge.width / n)
            slide_d.append(float(np.mean(res_slide.density_clean[:, cx - 4 : cx + 4, 0])))
            slide_out.append(float(np.mean(res_slide.output_linear_rgb[:, cx - 4 : cx + 4, :])))
        # Slide density DECREASES with exposure and clips near Dmin by +3..+5 stops
        self.assertGreater(slide_d[0], slide_d[3])
        self.assertLess(abs(slide_d[-1] - slide_d[-2]), 0.03, "Slide should clip highlights early (+4..+5 stops)")
        self.assertGreater(slide_out[-2], 0.92, "Slide highlights at +4 stops should approach clear white")

    def test_grain_size_invariant_between_28mm_and_50mm_on_36x24mm_frame(self):
        """Acceptance criterion: 28mm and 50mm shots have the same grain size relative to the 36x24mm frame."""
        stock = load_film_stock(FILMS_DIR / "kodak_trix_400.json")
        # Both lenses expose the same 36x24mm frame; even tested at different sensor pixel widths (e.g. 720 vs 1080 px)
        # grain autocorrelation width relative to frame width MUST match!
        frame_28 = make_synthetic_uniform_frame(720, 480, (0.18, 0.18, 0.18), focal_length_mm_35mm_eq=28.0)
        frame_50 = make_synthetic_uniform_frame(1080, 720, (0.18, 0.18, 0.18), focal_length_mm_35mm_eq=50.0)

        em_a = EmulsionConfig(enable_halation=False, enable_mtf=False, enable_grain=True, grain_seed=101)
        em_b = EmulsionConfig(enable_halation=False, enable_mtf=False, enable_grain=True, grain_seed=202)
        res_28 = develop_single_frame(frame_28, stock, emulsion_cfg=em_a, input_white_kelvin=5500.0)
        res_50 = develop_single_frame(frame_50, stock, emulsion_cfg=em_b, input_white_kelvin=5500.0)

        def measure_grain_fwhm_mm(density_2d: np.ndarray, frame_width_mm: float = 36.0) -> float:
            # Radial 1D horizontal autocorrelation via FFT -> measure half-maximum width in mm on 36mm gate
            x = density_2d - float(np.mean(density_2d))
            fft_x = np.fft.rfft(x, axis=1)
            ac = np.fft.irfft(fft_x * np.conj(fft_x), n=x.shape[1], axis=1).mean(axis=0)
            ac /= max(float(ac[0]), 1e-12)
            # Find fractional lag where autocorrelation drops below 0.5
            lags = np.arange(len(ac))
            below = np.where(ac < 0.5)[0]
            k = int(below[0])
            frac_lag = (k - 1) + (0.5 - ac[k - 1]) / (ac[k] - ac[k - 1])
            mm_per_px = frame_width_mm / x.shape[1]
            return float(2.0 * frac_lag * mm_per_px)

        fwhm_28_mm = measure_grain_fwhm_mm(res_28.density_final[..., 0])
        fwhm_50_mm = measure_grain_fwhm_mm(res_50.density_final[..., 0])
        rel_diff = abs(fwhm_28_mm - fwhm_50_mm) / max(fwhm_50_mm, 1e-6)
        self.assertLess(
            rel_diff,
            0.15,
            f"Grain physical FWHM on 36x24mm frame diverged: 28mm={fwhm_28_mm:.4f}mm vs 50mm={fwhm_50_mm:.4f}mm",
        )

    def test_fixed_film_white_balance_never_auto(self):
        """Warm 3200K scene stays warm on 5500K daylight film; 5500K scene shifts cool on 3200K tungsten film."""
        warm_scene = np.full((8, 8, 3), [0.35, 0.18, 0.08], dtype=np.float32)
        on_daylight = apply_fixed_film_white_balance(warm_scene, film_balance_kelvin=5500.0, input_white_kelvin=5500.0)
        # Warm scene must remain red-dominant on daylight film (never auto-neutralized!)
        self.assertGreater(float(on_daylight[0, 0, 0]), float(on_daylight[0, 0, 2]) * 3.0)

        neutral_daylight = np.full((8, 8, 3), [0.18, 0.18, 0.18], dtype=np.float32)
        on_tungsten = apply_fixed_film_white_balance(neutral_daylight, film_balance_kelvin=3200.0, input_white_kelvin=5500.0)
        # Daylight scene on 3200K tungsten film must shift strongly blue!
        self.assertGreater(float(on_tungsten[0, 0, 2]), float(on_tungsten[0, 0, 0]) * 1.4)

    def test_multi_exposure_sums_in_exposure_domain_and_halation_glows_red(self):
        stock = load_film_stock(FILMS_DIR / "kodak_portra_400.json")
        em = EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False)
        meter = MeterReading(1.5, 1.0 / 125.0, 100.0)
        t_eq = metered_shutter_for_iso_dial(meter, 2.8, 400.0)
        virt_half = VirtualCameraSettings(2.8, t_eq * 0.5)  # -1 stop each
        virt_full = VirtualCameraSettings(2.8, t_eq)        # 0 stop single

        f = make_synthetic_uniform_frame(32, 32, (0.18, 0.18, 0.18))
        r_single = develop_exposures([ExposureFrameInput(f, meter, virt_full)], stock, emulsion_cfg=em, input_white_kelvin=5500.0)
        r_double = develop_exposures(
            [ExposureFrameInput(f, meter, virt_half), ExposureFrameInput(f, meter, virt_half)],
            stock,
            emulsion_cfg=em,
            input_white_kelvin=5500.0,
        )
        # Two identical -1 stop exposures summed in Step 4 MUST equal one 0-stop exposure!
        self.assertLess(float(np.max(np.abs(r_single.density_clean - r_double.density_clean))), 1e-5)

        # Halation check: bright specular spot creates red-biased halo decaying radially into dark surround
        spot = make_synthetic_uniform_frame(120, 80, (0.02, 0.02, 0.02))
        spot.linear_rgb[30:50, 50:70, :] = 6.0  # intense highlight
        r_hal = develop_single_frame(spot, stock, emulsion_cfg=EmulsionConfig(enable_halation=True, enable_grain=False, enable_mtf=False), input_white_kelvin=5500.0)
        r_nohal = develop_single_frame(spot, stock, emulsion_cfg=EmulsionConfig(enable_halation=False, enable_grain=False, enable_mtf=False), input_white_kelvin=5500.0)
        # 1 px (0.30 mm) vs 3 px (0.90 mm) outside spot edge
        diff_near = r_hal.exposure_rgb[40, 49, :] - r_nohal.exposure_rgb[40, 49, :]
        diff_far = r_hal.exposure_rgb[40, 47, :] - r_nohal.exposure_rgb[40, 47, :]
        self.assertGreater(float(diff_near[0]), float(diff_near[1]) * 2.0)
        self.assertGreater(float(diff_near[0]), 0.02)
        self.assertGreater(float(diff_far[0]), 0.002)
        self.assertGreater(float(diff_near[0]), float(diff_far[0]))

    def test_optics_vignetting_dof_and_rawpy_available(self):
        import rawpy
        self.assertTrue(hasattr(rawpy, "imread"))

        # Vignetting darkens corners relative to center
        uniform = make_synthetic_uniform_frame(96, 64, (0.18, 0.18, 0.18))
        stock = load_film_stock(FILMS_DIR / "kodak_portra_400.json")
        opt = OpticsConfig(enabled=True, vignetting_strength=0.35)
        r_vig = develop_single_frame(
            uniform, stock, optics=opt,
            emulsion_cfg=EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False),
            input_white_kelvin=5500.0,
        )
        center_e = float(r_vig.exposure_rgb[32, 48, 1])
        corner_e = float(r_vig.exposure_rgb[0, 0, 1])
        self.assertLess(corner_e, center_e * 0.70)

        # Near-DOF with depth map blurs background step edge more than in-focus foreground step edge
        scene = make_synthetic_uniform_frame(96, 64, (0.05, 0.05, 0.05))
        scene.linear_rgb[:, 24:48, :] = 0.60  # foreground stripe (focus plane = 1.0 m)
        scene.linear_rgb[:, 72:96, :] = 0.60  # background stripe (distance = 10.0 m)
        depth = np.full((64, 96), 1.0, dtype=np.float32)
        depth[:, 48:] = 10.0
        opt_dof = OpticsConfig(enabled=True, dof_aperture_f=1.4, dof_focus_distance_m=1.0, dof_focal_length_mm=50.0)
        r_dof = develop_single_frame(
            scene, stock, optics=opt_dof, depth_meters=depth,
            emulsion_cfg=EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False),
            input_white_kelvin=5500.0,
        )
        fg_grad = float(abs(r_dof.exposure_rgb[32, 24, 1] - r_dof.exposure_rgb[32, 23, 1]))
        bg_grad = float(abs(r_dof.exposure_rgb[32, 72, 1] - r_dof.exposure_rgb[32, 71, 1]))
        self.assertGreater(fg_grad, bg_grad * 1.3)

    def test_bw_paper_contrast_grades_and_scan_warm_cool_and_push_pull(self):
        trix = load_film_stock(FILMS_DIR / "kodak_trix_400.json")
        wedge = make_synthetic_step_wedge_frame(width=180, height=24, stops=(-2.0, 0.0, 2.0))
        em = EmulsionConfig(enable_grain=False, enable_halation=False, enable_mtf=False)

        r_soft = develop_single_frame(wedge, trix, emulsion_cfg=em, output_cfg=OutputConfig(bw_paper_grade=1.0), input_white_kelvin=5500.0)
        r_hard = develop_single_frame(wedge, trix, emulsion_cfg=em, output_cfg=OutputConfig(bw_paper_grade=4.5), input_white_kelvin=5500.0)
        span_soft = float(r_soft.output_linear_rgb[12, 150, 0] - r_soft.output_linear_rgb[12, 30, 0])
        span_hard = float(r_hard.output_linear_rgb[12, 150, 0] - r_hard.output_linear_rgb[12, 30, 0])
        self.assertGreater(span_hard, span_soft + 0.15)

        # Tri-X push +2 (12 min D-76) produces steeper density than pull -1 (6 min D-76)
        r_pull = develop_single_frame(wedge, trix, emulsion_cfg=EmulsionConfig(push_pull="pull_1", enable_grain=False, enable_halation=False, enable_mtf=False), input_white_kelvin=5500.0)
        r_push = develop_single_frame(wedge, trix, emulsion_cfg=EmulsionConfig(push_pull="push_2", enable_grain=False, enable_halation=False, enable_mtf=False), input_white_kelvin=5500.0)
        d_span_pull = float(r_pull.density_clean[12, 150, 0] - r_pull.density_clean[12, 30, 0])
        d_span_push = float(r_push.density_clean[12, 150, 0] - r_push.density_clean[12, 30, 0])
        self.assertGreater(d_span_push, d_span_pull + 0.25)

        # Color scan warm vs cool produces expected R/B ratio difference
        gold = load_film_stock(FILMS_DIR / "kodak_gold_200.json")
        gray = make_synthetic_uniform_frame(32, 32, (0.18, 0.18, 0.18))
        r_warm = develop_single_frame(gray, gold, emulsion_cfg=em, output_cfg=OutputConfig(mode="scan_warm"), input_white_kelvin=5500.0)
        r_cool = develop_single_frame(gray, gold, emulsion_cfg=em, output_cfg=OutputConfig(mode="scan_cool"), input_white_kelvin=5500.0)
        self.assertGreater(float(r_warm.output_linear_rgb[16, 16, 0]), float(r_warm.output_linear_rgb[16, 16, 2]))
        self.assertGreater(float(r_cool.output_linear_rgb[16, 16, 2]), float(r_cool.output_linear_rgb[16, 16, 0]))

    def test_tiff_16bit_roundtrip_and_cli_end_to_end(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp_dir = Path(tmp)
            # 16-bit RGB TIFF roundtrip accuracy (< 1/65535)
            img = np.linspace(0.0, 1.0, 48 * 32 * 3, dtype=np.float32).reshape((32, 48, 3))
            tiff_p = tmp_dir / "roundtrip.tiff"
            write_tiff_16bit_rgb(tiff_p, img)
            loaded = read_tiff_16bit_rgb(tiff_p)
            self.assertEqual(loaded.shape, img.shape)
            self.assertLess(float(np.max(np.abs(loaded - img))), 2e-5)

            # End-to-end CLI on all 3 Batch-1 stocks (with optics, grain, halation enabled)
            for fp in BATCH1_FILES:
                rc = cli_main([
                    "--film", str(fp),
                    "--synthetic", "chart",
                    "--out-dir", str(tmp_dir),
                    "--optics",
                ])
                self.assertEqual(rc, 0)
            tiffs = list(tmp_dir.glob("synthetic_chart_*.tiff"))
            jpgs = list(tmp_dir.glob("synthetic_chart_*.jpg"))
            self.assertEqual(len(tiffs), 3)
            self.assertEqual(len(jpgs), 3)


if __name__ == "__main__":
    unittest.main(verbosity=2)
