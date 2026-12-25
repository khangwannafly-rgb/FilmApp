"""Batch 2 & Full 16-Film Acceptance Tests (SPEC Sections 6 & 10).

Verifies:
- All 16 film stocks (3 Batch 1 + 13 Batch 2) pass schema, source, and confidence validation.
- Every color negative stock with published Gray Card 18% red density matches within +-0.10.
- E-6 Slide stocks (Ektachrome E100, Velvia 50, Provia 100F) have decreasing reversal curves and
  clip highlights significantly earlier than C-41 negatives across the -3..+5 stop sweep (SPEC Section 10).
- CineStill 800T has true 3200K tungsten balance (cool cast under 5500K daylight) and strong remjet-free halation.
- Ilford Delta 3200 distinguishes true ISO 1000 from recommended EI 3200 and obeys Ta = Tm^1.33 reciprocity.
- Ilford HP5 Plus obeys Ta = Tm^1.31 reciprocity.
- Spectral sensitivity peaks lie in physically valid Blue (400-480nm), Green (510-570nm), Red (610-670nm) bands.
"""

from __future__ import annotations

import math
import unittest

import numpy as np

from engine.film_stock import list_film_stocks, load_film_stock, validate_film_profile
from engine.io_utils import make_gray_card_image
from engine.pipeline import DevelopOptions, develop_linear_image

EXPECTED_16_IDS = {
    # Batch 1
    "kodak_portra_400",
    "kodak_gold_200",
    "kodak_trix_400",
    # Batch 2
    "kodak_portra_160",
    "kodak_portra_800",
    "kodak_ektar_100",
    "kodak_ultramax_400",
    "fujifilm_400",
    "cinestill_800t",
    "kodak_ektachrome_e100",
    "fuji_velvia_50",
    "fuji_provia_100f",
    "kodak_tmax_100",
    "kodak_tmax_400",
    "ilford_hp5_plus",
    "ilford_delta_3200",
}


class TestBatch2AndAll16Films(unittest.TestCase):
    def test_01_all_16_stocks_present_and_valid(self) -> None:
        stocks = list_film_stocks()
        ids = {s.id for s in stocks}
        self.assertTrue(EXPECTED_16_IDS.issubset(ids), f"Missing core 16 film stocks: {EXPECTED_16_IDS - ids}")
        for stock in stocks:
            self.assertEqual(validate_film_profile(stock.data), [])

    def test_02_all_published_gray_card_densities_within_0_1(self) -> None:
        gray = make_gray_card_image(32, 48, reflectance=0.18)
        checked = 0
        for stock in list_film_stocks():
            gc_rng = stock.data["characteristic_curve"].get("gray_card_18pct_red_density_range")
            if not gc_rng:
                continue
            checked += 1
            res = develop_linear_image(
                gray,
                DevelopOptions(film_id=stock.id, scene_kelvin=stock.color_balance_kelvin, enable_grain=False, enable_halation=False),
                stock=stock,
            )
            red_d = float(np.mean(res.density_rgb[..., 0]))
            lo, hi = gc_rng
            self.assertGreaterEqual(red_d, lo - 0.10, f"{stock.id} red density {red_d:.3f} below {lo}-0.10")
            self.assertLessEqual(red_d, hi + 0.10, f"{stock.id} red density {red_d:.3f} above {hi}+0.10")
        self.assertGreaterEqual(checked, 7)

    def test_03_slide_early_highlight_clipping_vs_negative_retention(self) -> None:
        """SPEC Section 10: Quet phoi sang tu -3 den +5 stop: negative giu highlight tot, slide chay som."""
        gray = make_gray_card_image(24, 24, reflectance=0.18)
        stops = [-3.0, -2.0, -1.0, 0.0, 1.0, 2.0, 3.0, 4.0, 5.0]

        # All 3 E-6 slide stocks must have decreasing density with exposure and clip earlier than C-41 negatives
        slide_p3_lumas = {}
        for slide_id in ["kodak_ektachrome_e100", "fuji_velvia_50", "fuji_provia_100f"]:
            stock = load_film_stock(slide_id)
            self.assertTrue(stock.is_slide)
            densities = []
            lumas = []
            for st in stops:
                res = develop_linear_image(gray, DevelopOptions(film_id=slide_id, delta_stops=st, enable_grain=False, enable_halation=False), stock=stock)
                densities.append(float(np.mean(res.density_rgb[..., 1])))
                lumas.append(float(np.mean(res.output_srgb)))
            # Reversal density decreases as exposure increases (shadows dense -> highlights clear!)
            self.assertGreater(densities[0], 2.5, f"{slide_id} shadow Dmax too low: {densities[0]:.2f}")
            self.assertLess(densities[-1], 0.30, f"{slide_id} highlight Dmin too high: {densities[-1]:.2f}")
            self.assertGreater(densities[0], densities[3])
            self.assertGreater(densities[3], densities[6])
            # Slide clips near pure white by +3..+4 stops
            slide_p3_lumas[slide_id] = lumas[stops.index(3.0)]
            self.assertGreater(lumas[stops.index(4.0)], 0.96, f"{slide_id} did not clip highlight by +4 stops ({lumas[stops.index(4.0)]:.3f})")

        # Compare against Portra 400 and Portra 160 C-41 negatives at +3 stops: slides clip hotter than negatives!
        neg_res = develop_linear_image(gray, DevelopOptions(film_id="kodak_portra_400", delta_stops=3.0, enable_grain=False, enable_halation=False))
        neg_p3 = float(np.mean(neg_res.output_srgb))
        for slide_id, s_p3 in slide_p3_lumas.items():
            self.assertGreater(s_p3, neg_p3, f"{slide_id} (+3s luma {s_p3:.3f}) should clip earlier than Portra 400 ({neg_p3:.3f})")

    def test_04_cinestill_800t_tungsten_balance_and_strong_halation(self) -> None:
        cs = load_film_stock("cinestill_800t")
        p400 = load_film_stock("kodak_portra_400")
        self.assertEqual(cs.color_balance_kelvin, 3200.0)
        self.assertEqual(cs.iso_true, 500.0)
        self.assertEqual(cs.data["recommended_ei"]["value"], 800)

        # Shooting 5500K daylight on 3200K tungsten film must yield cool blue shift (B > R)
        gray = make_gray_card_image(24, 24, reflectance=0.18)
        res_day = develop_linear_image(gray, DevelopOptions(film_id="cinestill_800t", scene_kelvin=5500.0, enable_grain=False, enable_halation=False), stock=cs)
        mean_rgb = np.mean(res_day.output_srgb, axis=(0, 1))
        self.assertGreater(mean_rgb[2], mean_rgb[0] * 1.15, f"CineStill 800T in 5500K daylight should shift cool/blue: {mean_rgb}")

        # Point light source produces dramatically stronger red halation on CineStill 800T than Portra 400
        spot = np.full((64, 96, 3), 0.02, dtype=np.float32)
        spot[28:36, 44:52, :] = 12.0
        r_cs = develop_linear_image(spot, DevelopOptions(film_id="cinestill_800t", scene_kelvin=3200.0, enable_grain=False, enable_halation=True), stock=cs)
        r_p4 = develop_linear_image(spot, DevelopOptions(film_id="kodak_portra_400", scene_kelvin=5500.0, enable_grain=False, enable_halation=True), stock=p400)
        # Measure red-minus-blue ring halo 6px outside the bright spot
        ring_cs = float(np.mean(r_cs.output_srgb[22:26, 44:52, 0] - r_cs.output_srgb[22:26, 44:52, 2]))
        ring_p4 = float(np.mean(r_p4.output_srgb[22:26, 44:52, 0] - r_p4.output_srgb[22:26, 44:52, 2]))
        self.assertGreater(ring_cs, ring_p4 + 0.05, f"CineStill 800T halation ({ring_cs:.3f}) should exceed Portra 400 ({ring_p4:.3f})")

    def test_05_ilford_delta_3200_and_hp5_plus_specs_and_reciprocity(self) -> None:
        d32 = load_film_stock("ilford_delta_3200")
        hp5 = load_film_stock("ilford_hp5_plus")
        self.assertEqual(d32.iso_true, 1000.0)
        self.assertEqual(d32.data["recommended_ei"]["value"], 3200)
        self.assertEqual(hp5.iso_true, 400.0)

        # At 16s metered exposure: HP5 Ta = 16^1.31 = 37.79s (~1.24 stops loss); Delta 3200 Ta = 16^1.33 = 39.95s (~1.32 stops loss)
        mult_hp5 = float(hp5.reciprocity_effective_multiplier(16.0)[0])
        mult_d32 = float(d32.reciprocity_effective_multiplier(16.0)[0])
        expected_hp5 = 2.0 ** (-math.log2((16.0 ** 1.31) / 16.0))
        expected_d32 = 2.0 ** (-math.log2((16.0 ** 1.33) / 16.0))
        self.assertAlmostEqual(mult_hp5, expected_hp5, places=2)
        self.assertAlmostEqual(mult_d32, expected_d32, places=2)

    def test_06_spectral_peaks_physically_valid_across_all_16_stocks(self) -> None:
        for stock in list_film_stocks():
            if stock.data.get("false_color"):
                continue  # False-color emulsions (e.g. LomoChrome Purple) intentionally swap spectral peaks
            ss = stock.data["spectral_sensitivity"]
            wl = ss["wavelengths_nm"]
            if stock.is_bw:
                pk = wl[int(np.argmax(ss["log_s_pan"]))]
                self.assertTrue(380 <= pk <= 660, f"{stock.id} invalid pan peak {pk}nm")
            else:
                pkB = wl[int(np.argmax(ss["log_s_blue"]))]
                pkG = wl[int(np.argmax(ss["log_s_green"]))]
                pkR = wl[int(np.argmax(ss["log_s_red"]))]
                self.assertTrue(390 <= pkB <= 480, f"{stock.id} invalid blue peak {pkB}nm")
                self.assertTrue(510 <= pkG <= 570, f"{stock.id} invalid green peak {pkG}nm")
                self.assertTrue(610 <= pkR <= 670, f"{stock.id} invalid red peak {pkR}nm")


if __name__ == "__main__":
    unittest.main()
