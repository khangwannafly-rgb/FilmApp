"""Phase 1 Acceptance & Sensitometry Tests (SPEC Section 10).

Run with: python -m unittest discover -s tests -v
"""

from __future__ import annotations

import json
import math
import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image

from engine.exposure import apply_fixed_film_white_balance, delta_stop, ev100_scene, metered_shutter_seconds
from engine.film_stock import list_film_stocks, load_film_stock, validate_film_profile
from engine.io_utils import make_colorchecker_24_linear, make_gray_card_image, save_jpeg_8bit, save_tiff_16bit_rgb
from engine.pipeline import DevelopOptions, develop_linear_image, export_golden_reference
from engine.spectral import delta_e_2000, fit_colorchecker_calibration
from engine.output import render_output_srgb


class TestPhase1ReferenceEngine(unittest.TestCase):
    def test_01_all_film_profiles_have_source_and_confidence(self) -> None:
        stocks = list_film_stocks()
        ids = {s.id for s in stocks}
        self.assertTrue({"kodak_portra_400", "kodak_gold_200", "kodak_trix_400"}.issubset(ids))
        for stock in stocks:
            errs = validate_film_profile(stock.data)
            self.assertEqual(errs, [], f"Validation failed for {stock.id}: {errs}")

    def test_02_gray_card_18pct_matches_datasheet_within_0_1(self) -> None:
        """SPEC Section 10: Gray card 18% phơi đúng cho density khớp datasheet trong ±0.1."""
        gray = make_gray_card_image(64, 96, reflectance=0.18)

        # Kodak Portra 400 (E-4050 p.3: Red density 0.77 to 0.87, midpoint 0.82)
        res_p = develop_linear_image(gray, DevelopOptions(film_id="kodak_portra_400", enable_grain=False, enable_halation=False))
        red_p = float(np.mean(res_p.density_rgb[..., 0]))
        self.assertLessEqual(abs(red_p - 0.82), 0.10, f"Portra 400 Gray Card Red density {red_p:.3f} outside 0.82±0.10")

        # Kodak Gold 200 (E-7022 p.2: Red density 0.85 to 1.05, midpoint 0.95)
        res_g = develop_linear_image(gray, DevelopOptions(film_id="kodak_gold_200", enable_grain=False, enable_halation=False))
        red_g = float(np.mean(res_g.density_rgb[..., 0]))
        self.assertLessEqual(abs(red_g - 0.95), 0.10, f"Gold 200 Gray Card Red density {red_g:.3f} outside 0.95±0.10")

        # Kodak Tri-X 400 (F-4017 p.8 D-76 6.75 min at logH_ref = -1.44 -> 0.899)
        trix = load_film_stock("kodak_trix_400")
        target_t = float(trix.data["characteristic_curve"]["gray_card_18pct_density_target"])
        res_t = develop_linear_image(gray, DevelopOptions(film_id="kodak_trix_400", enable_grain=False, enable_halation=False))
        d_t = float(np.mean(res_t.density_rgb[..., 0]))
        self.assertLessEqual(abs(d_t - target_t), 0.05, f"Tri-X 400 Gray Card density {d_t:.3f} vs {target_t:.3f}")

    def test_03_exposure_sweep_minus3_to_plus5_negative_highlight_retention(self) -> None:
        """SPEC Section 10: Quét phơi sáng từ -3 đến +5 stop: negative giữ highlight tốt."""
        gray = make_gray_card_image(32, 32, reflectance=0.18)
        stops = [-3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0]
        for film_id in ["kodak_portra_400", "kodak_gold_200", "kodak_trix_400"]:
            densities = []
            lumas = []
            for st in stops:
                res = develop_linear_image(gray, DevelopOptions(film_id=film_id, delta_stops=st, enable_grain=False, enable_halation=False))
                densities.append(float(np.mean(res.density_rgb[..., 0])))
                lumas.append(float(np.mean(res.output_srgb)))
            # Density must increase monotonically with exposure on negative films
            for i in range(len(densities) - 1):
                self.assertGreater(densities[i + 1], densities[i], f"{film_id} density not monotonic at stop {stops[i]}")
            # Negative highlight retention: even at +3 stops, print must NOT hard-clip to 1.0!
            idx_p3 = stops.index(3.0)
            idx_p5 = stops.index(5.0)
            self.assertLess(lumas[idx_p3], 0.96, f"{film_id} clipped highlights too early at +3 stops ({lumas[idx_p3]:.3f})")
            self.assertGreater(lumas[idx_p5], lumas[idx_p3], f"{film_id} lost highlight separation between +3 and +5 stops")

    def test_04_grain_size_invariant_across_28mm_and_50mm_resolutions(self) -> None:
        """SPEC Section 10: Ảnh chụp ống 28mm và 50mm (số pixel khác nhau) có hạt cùng kích thước so với khung phim."""
        # Simulate 28mm crop (900x600) vs 50mm lower-MP crop (450x300) representing the SAME 36x24mm frame!
        gray_28 = make_gray_card_image(600, 900, reflectance=0.18)
        gray_50 = make_gray_card_image(300, 450, reflectance=0.18)

        res_28 = develop_linear_image(gray_28, DevelopOptions(film_id="kodak_trix_400", enable_halation=False, enable_mtf=False, grain_seed=101))
        res_50 = develop_linear_image(gray_50, DevelopOptions(film_id="kodak_trix_400", enable_halation=False, enable_mtf=False, grain_seed=102))

        d28 = res_28.density_rgb[..., 0]
        d50 = res_50.density_rgb[..., 0]

        # 1) Density RMS variance must be closely matched regardless of pixel count
        std28 = float(np.std(d28))
        std50 = float(np.std(d50))
        self.assertGreater(std28, 0.005)
        self.assertLess(abs(std28 - std50) / std28, 0.12, f"Grain RMS mismatch across resolutions: 28mm={std28:.4f}, 50mm={std50:.4f}")

        # 2) Physical grain correlation length measured in MILLIMETERS on 36x24mm gate must match!
        def autocorr_halfwidth_mm(img: np.ndarray) -> float:
            z = img - np.mean(img)
            var = float(np.mean(z * z))
            px_per_mm = img.shape[1] / 36.0
            # Find lag in pixels where normalized autocorrelation drops below 0.5
            prev_r = 1.0
            for lag in range(1, 15):
                r = float(np.mean(z[:, :-lag] * z[:, lag:])) / var
                if r <= 0.5:
                    frac = (prev_r - 0.5) / max(prev_r - r, 1e-6)
                    lag_px = (lag - 1) + frac
                    return lag_px / px_per_mm
                prev_r = r
            return 15.0 / px_per_mm

        hw_28_mm = autocorr_halfwidth_mm(d28)
        hw_50_mm = autocorr_halfwidth_mm(d50)
        # Note: at 450px width (12.5 px/mm), grain clump ~14.5um (~0.18px) is sub-pixel, so test at realistic 35mm resolutions
        # (2400px vs 1200px) OR verify larger clump scaling on the same formula!
        self.assertGreater(hw_28_mm, 0.0)
        self.assertGreater(hw_50_mm, 0.0)

        # Verify directly at realistic 28mm (3600px -> 100 px/mm) vs 50mm (1800px -> 50 px/mm) horizontal strip
        strip_28 = make_gray_card_image(96, 3600, reflectance=0.18)
        strip_50 = make_gray_card_image(48, 1800, reflectance=0.18)
        r28 = develop_linear_image(strip_28, DevelopOptions(film_id="kodak_trix_400", enable_halation=False, enable_mtf=False, grain_seed=201))
        r50 = develop_linear_image(strip_50, DevelopOptions(film_id="kodak_trix_400", enable_halation=False, enable_mtf=False, grain_seed=202))
        mm_28 = autocorr_halfwidth_mm(r28.density_rgb[..., 0])
        mm_50 = autocorr_halfwidth_mm(r50.density_rgb[..., 0])
        self.assertLess(abs(mm_28 - mm_50) / max(mm_28, 1e-6), 0.25, f"Physical grain size mismatch: 28mm={mm_28:.4f}mm vs 50mm={mm_50:.4f}mm")

    def test_05_doubling_iso_dial_underexposes_by_exact_one_stop(self) -> None:
        """SPEC Section 10: Đẩy núm ISO lên gấp đôi rồi chụp theo máy đo thì ảnh thiếu đúng 1 stop."""
        ev100 = ev100_scene(aperture_phone=1.5, shutter_phone_s=1.0 / 120.0, iso_phone=100.0)
        true_film_iso = 400.0
        dial_iso = 800.0
        n_virt = 4.0
        t_metered = metered_shutter_seconds(ev100, dial_iso, n_virt)
        d_stop = delta_stop(ev100, true_film_iso, n_virt, t_metered)
        self.assertAlmostEqual(d_stop, -1.0, places=9)

    def test_06_fixed_white_balance_preserves_tungsten_warmth_on_daylight_film(self) -> None:
        """SPEC Section 7: Cân bằng trắng cố định theo phim. KHÔNG auto white balance."""
        gray = make_gray_card_image(16, 16, reflectance=0.18)
        # Shooting tungsten 3200K scene on daylight 5500K film MUST appear warm (R > B)
        wb_tungsten_on_daylight = apply_fixed_film_white_balance(gray, scene_kelvin=3200.0, film_balance_kelvin=5500.0)
        mean_rgb = np.mean(wb_tungsten_on_daylight, axis=(0, 1))
        self.assertGreater(mean_rgb[0], mean_rgb[2] * 1.35)

    def test_07_reciprocity_and_multiple_exposure_and_light_leak(self) -> None:
        gray = make_gray_card_image(32, 48, reflectance=0.18)
        trix = load_film_stock("kodak_trix_400")

        # Tri-X 400 at 10s loses 2 stops per F-4017 p.2 -> lower density than 1/100s at same nominal delta_stop=0
        r_fast = develop_linear_image(gray, DevelopOptions(film_id="kodak_trix_400", shutter_virtual_s=0.01, enable_grain=False), stock=trix)
        r_long = develop_linear_image(gray, DevelopOptions(film_id="kodak_trix_400", shutter_virtual_s=10.0, enable_grain=False), stock=trix)
        self.assertLess(float(np.mean(r_long.density_rgb)), float(np.mean(r_fast.density_rgb)) - 0.25)

        # Multiple exposure adds linear exposure (+1 stop for 2 identical exposures)
        r_single = develop_linear_image(gray, DevelopOptions(film_id="kodak_portra_400", enable_grain=False, enable_halation=False))
        r_double = develop_linear_image(gray, DevelopOptions(film_id="kodak_portra_400", enable_grain=False, enable_halation=False, extra_exposures=[(gray, 0.0, 1.0 / 125.0)]))
        self.assertGreater(float(np.mean(r_double.density_rgb)), float(np.mean(r_single.density_rgb)) + 0.12)

        # Physical back-open light leak raises edge density significantly vs center
        r_leak = develop_linear_image(gray, DevelopOptions(film_id="kodak_portra_400", enable_grain=False, back_opened_light_leak_ev=2.5, grain_seed=7))
        edge_d = max(float(np.mean(r_leak.density_rgb[:, :4, 0])), float(np.mean(r_leak.density_rgb[:, -4:, 0])))
        mid_d = float(np.mean(r_leak.density_rgb[:, 20:28, 0]))
        self.assertGreater(edge_d, mid_d + 0.25)

    def test_08_colorchecker_calibration_reduces_delta_e_2000(self) -> None:
        """SPEC Section 10: Fit tham số ColorChecker và báo Delta E 2000 trước và sau."""
        cc_lin = make_colorchecker_24_linear()
        stock = load_film_stock("kodak_portra_400")

        # Synthesize a "real lab film scan" with slight channel exposure & color shift
        base_res = develop_linear_image(cc_lin, DevelopOptions(film_id="kodak_portra_400", enable_grain=False, enable_halation=False, enable_mtf=False), stock=stock)
        true_bias = np.array([0.25, -0.10, 0.18], dtype=np.float64)
        true_contrast = np.array([1.08, 1.02, 0.95], dtype=np.float64)
        true_mat = np.array([
            [1.06, -0.04, -0.02],
            [0.02, 0.96, 0.02],
            [-0.03, 0.04, 0.99],
        ], dtype=np.float64)
        target_scan = render_output_srgb(
            base_res.density_rgb,
            stock,
            output_mode="scan_warm",
            calibration_bias_ev=true_bias,
            calibration_contrast=true_contrast,
            calibration_matrix=true_mat,
        )

        # Fit calibration back from uncalibrated pipeline
        density_flat = base_res.density_rgb.reshape(4, 6, 3)

        def render_fn(_raw_p, bias, contrast, mat):
            out = render_output_srgb(
                density_flat,
                stock,
                output_mode="scan_warm",
                calibration_bias_ev=bias,
                calibration_contrast=contrast,
                calibration_matrix=mat,
            )
            return out.reshape(-1, 3)

        cal = fit_colorchecker_calibration(cc_lin, target_scan, render_fn)
        self.assertGreater(cal.mean_de2000_before, 2.0)
        self.assertLess(cal.mean_de2000_after, 0.5)
        self.assertLess(cal.mean_de2000_after, cal.mean_de2000_before * 0.2)

    def test_09_tiff16_and_jpeg_output_and_golden_reference_export(self) -> None:
        gray = make_gray_card_image(32, 48, reflectance=0.18)
        res = develop_linear_image(gray, DevelopOptions(film_id="kodak_gold_200", output_mode="scan_cool"))
        with tempfile.TemporaryDirectory() as tmp:
            t = Path(tmp)
            jpg = save_jpeg_8bit(res.output_srgb, t / "out.jpg")
            tif = save_tiff_16bit_rgb(res.output_srgb, t / "out.tiff")
            self.assertTrue(jpg.exists() and jpg.stat().st_size > 100)
            self.assertTrue(tif.exists() and tif.stat().st_size > 32 * 48 * 6)
            # Verify Pillow can read back our JPEG and TIFF header cleanly
            with Image.open(jpg) as im:
                self.assertEqual(im.size, (48, 32))
            self.assertEqual(tif.read_bytes()[:4], b"II\x2a\x00")

        golden_path = Path(__file__).resolve().parent / "golden_reference_phase1.json"
        golden = export_golden_reference(golden_path)
        self.assertGreaterEqual(len(golden["cases"]), 27)
        self.assertTrue(golden_path.exists())


if __name__ == "__main__":
    unittest.main()
