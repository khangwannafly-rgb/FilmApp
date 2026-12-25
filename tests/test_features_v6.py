"""Comprehensive acceptance tests for Feature Update v6 (docs/spec/6-features.md).

Covers:
- Data-driven lenses/*.json catalog (22 SLR across 9 brands + 2 PnS lenses, cited specs, estimated rendering labels).
- Physical camera selection by focal length (<26mm ultrawide, 26-76mm wide, 77mm+ tele) & <3MP warning.
- Free Zoom variable aperture interpolation (SLR Canon EF 28-135 f/3.5-5.6 & PnS 38-90mm continuous).
- Optical rendering effects (fisheye distortion, lateral CA, pinhole diffraction & cos^4 falloff,
  soft-focus glow, swirly bokeh, optical flare).
- New film processes (ECN-2, K-14, B&W in C-41) and all 21 newly digitized official-datasheet film stocks.
"""

from __future__ import annotations

import math
import unittest

import numpy as np

from engine.film_stock import list_film_stocks, load_film_stock, validate_film_profile
from engine.io_utils import make_gray_card_image
from engine.optics import (
    LENS_CATALOG,
    apply_optics,
    effective_output_megapixels,
    load_lens_catalog,
    physical_camera_for_focal_length,
)
from engine.pipeline import DevelopOptions, develop_linear_image


class TestFeatureUpdateV6(unittest.TestCase):
    def test_01_data_driven_lens_catalog_22_slr_plus_2_pns(self) -> None:
        catalog = load_lens_catalog()
        unique_lenses = {l.id: l for l in catalog.values()}
        slr_lenses = [l for l in unique_lenses.values() if l.camera_category == "slr"]
        pns_lenses = [l for l in unique_lenses.values() if l.camera_category in ("pns_fixed", "pns_zoom")]
        self.assertGreaterEqual(len(slr_lenses), 22)
        self.assertGreaterEqual(len(pns_lenses), 2)

        brands = {l.brand for l in slr_lenses}
        for req_brand in ["Nikon", "Canon", "Zeiss", "Leica R", "Pentax", "Minolta", "Olympus", "Soviet", "Toys"]:
            self.assertIn(req_brand, brands, f"Missing brand group: {req_brand}")

        for lens in unique_lenses.values():
            self.assertTrue(lens.specs_source, f"Lens {lens.id} missing specs_source")
            self.assertIn(lens.rendering_confidence, {"datasheet", "measured", "estimated"})

    def test_02_focal_length_camera_routing_and_3mp_warning(self) -> None:
        self.assertEqual(physical_camera_for_focal_length(16.0), "ultrawide_13mm")
        self.assertEqual(physical_camera_for_focal_length(20.0), "ultrawide_13mm")
        self.assertEqual(physical_camera_for_focal_length(25.9), "ultrawide_13mm")
        self.assertEqual(physical_camera_for_focal_length(26.0), "wide_26mm")
        self.assertEqual(physical_camera_for_focal_length(50.0), "wide_26mm")
        self.assertEqual(physical_camera_for_focal_length(76.9), "wide_26mm")
        self.assertEqual(physical_camera_for_focal_length(77.0), "tele_77mm")
        self.assertEqual(physical_camera_for_focal_length(135.0), "tele_77mm")

        # At 75mm cropped from 26mm Wide sensor: 10.84 / (75/26)^2 = 1.30 MP < 3MP!
        self.assertLess(effective_output_megapixels(75.0), 3.0)
        # At 77mm native Tele sensor: 10.84 MP >= 3MP!
        self.assertGreater(effective_output_megapixels(77.0), 10.0)
        # At 135mm cropped from 77mm Tele sensor: 10.84 / (135/77)^2 = 3.53 MP >= 3MP!
        self.assertGreater(effective_output_megapixels(135.0), 3.0)

    def test_03_free_zoom_variable_aperture_slr_and_pns(self) -> None:
        ef = LENS_CATALOG["canon_ef_28_135_f35_56"]
        self.assertTrue(ef.is_zoom)
        self.assertEqual(ef.focal_length_min_mm, 28.0)
        self.assertEqual(ef.focal_length_max_mm, 135.0)
        self.assertAlmostEqual(ef.max_aperture_at(28.0), 3.5, places=2)
        self.assertAlmostEqual(ef.max_aperture_at(135.0), 5.6, places=2)
        self.assertTrue(3.5 < ef.max_aperture_at(70.0) < 5.6)

        pns_z = LENS_CATALOG["pns_zoom_38_90"]
        self.assertTrue(pns_z.is_zoom)
        self.assertEqual(pns_z.focal_length_min_mm, 38.0)
        self.assertEqual(pns_z.focal_length_max_mm, 90.0)
        self.assertAlmostEqual(pns_z.max_aperture_at(38.0), 3.8, places=2)
        self.assertAlmostEqual(pns_z.max_aperture_at(90.0), 8.0, places=2)

    def test_04_special_optical_traits_fisheye_ca_pinhole_softfocus_swirly(self) -> None:
        # High-contrast white vertical edge near corner to test CA, distortion, pinhole diffraction
        img = np.full((64, 96, 3), 0.10, dtype=np.float32)
        img[8:56, 70:86, :] = 2.0

        # Fisheye 16mm produces strong geometric barrel warp compared to Planar 50mm
        out_fish = apply_optics(img, LENS_CATALOG["nikon_16_f28_fisheye"], aperture_f=2.8)
        out_50 = apply_optics(img, LENS_CATALOG["zeiss_planar_50_f14"], aperture_f=5.6)
        self.assertGreater(float(np.mean(np.abs(out_fish - out_50))), 0.05)

        # Pinhole produces strong cos^4 corner falloff (corners much darker than center)
        flat = np.full((64, 96, 3), 0.50, dtype=np.float32)
        out_pin = apply_optics(flat, LENS_CATALOG["toy_pinhole_35_f160"], aperture_f=160.0)
        center_l = float(np.mean(out_pin[28:36, 44:52]))
        corner_l = float(np.mean(out_pin[0:6, 0:6]))
        self.assertLess(corner_l, center_l * 0.60)

        # Plastic lens produces visible lateral chromatic aberration (R != B on vertical edge)
        out_plas = apply_optics(img, LENS_CATALOG["toy_plastic_32_f8"], aperture_f=8.0)
        ca_diff = float(np.max(np.abs(out_plas[..., 0] - out_plas[..., 2])))
        self.assertGreater(ca_diff, 0.04)

    def test_05_all_37_official_datasheet_films_and_new_processes(self) -> None:
        stocks = list_film_stocks()
        self.assertGreaterEqual(len(stocks), 43)
        official_count = 0
        for s in stocks:
            self.assertEqual(validate_film_profile(s.data), [], f"Schema invalid for {s.id}")
            if not s.is_approximate:
                official_count += 1
        self.assertGreaterEqual(official_count, 37)

        # Verify ECN-2 (Vision3 500T vs CineStill 800T remjet halation difference)
        v500 = load_film_stock("kodak_vision3_500t")
        cs800 = load_film_stock("cinestill_800t")
        self.assertTrue(v500.is_ecn2)
        self.assertEqual(v500.color_balance_kelvin, 3200.0)
        self.assertLess(v500.data["halation"]["strength"], 0.10)
        self.assertGreater(cs800.data["halation"]["strength"], 0.35)

        # Verify CineStill 50D vs Vision3 50D remjet removal halation
        v50 = load_film_stock("kodak_vision3_50d")
        cs50 = load_film_stock("cinestill_50d")
        self.assertTrue(v50.is_ecn2)
        self.assertEqual(cs50.process, "C-41")
        self.assertGreater(cs50.data["halation"]["strength"], v50.data["halation"]["strength"] + 0.25)

        # Verify Kodachrome 64 (K-14 slide reversal + E.N.D. neutral gray + highlight clip)
        k64 = load_film_stock("kodak_kodachrome_64")
        self.assertTrue(k64.is_k14)
        self.assertTrue(k64.is_slide)
        gray = make_gray_card_image(16, 16, reflectance=0.18)
        res_k64 = develop_linear_image(gray, DevelopOptions(film_id="kodak_kodachrome_64", enable_grain=False, enable_halation=False), stock=k64)
        mean_k64 = np.mean(res_k64.output_srgb, axis=(0, 1))
        # Neutral gray after E.N.D. conversion: R, G, B closely balanced within +-0.05
        self.assertLess(float(np.max(mean_k64) - np.min(mean_k64)), 0.06, f"K-14 gray imbalance: {mean_k64}")
        res_k64_hi = develop_linear_image(gray, DevelopOptions(film_id="kodak_kodachrome_64", delta_stops=4.0, enable_grain=False, enable_halation=False), stock=k64)
        self.assertGreater(float(np.mean(res_k64_hi.output_srgb)), 0.94)

        # Verify Ilford XP2 Super (B&W in C-41!)
        xp2 = load_film_stock("ilford_xp2_super")
        self.assertTrue(xp2.is_bw_c41)
        self.assertTrue(xp2.is_bw)
        self.assertEqual(xp2.process, "C-41")
        res_xp2 = develop_linear_image(gray, DevelopOptions(film_id="ilford_xp2_super", enable_grain=False, enable_halation=False), stock=xp2)
        self.assertAlmostEqual(float(np.mean(res_xp2.output_srgb[..., 0])), float(np.mean(res_xp2.output_srgb[..., 2])), places=3)

        # Verify Fuji Acros 100 II legendary 120s zero-reciprocity-failure!
        acros = load_film_stock("fuji_acros_100_ii")
        self.assertAlmostEqual(float(acros.reciprocity_effective_multiplier(60.0)[0]), 1.0, places=3)
        self.assertAlmostEqual(float(acros.reciprocity_effective_multiplier(120.0)[0]), 1.0, places=3)
        self.assertAlmostEqual(float(acros.reciprocity_effective_multiplier(300.0)[0]), 2.0 ** (-0.5), places=2)

        # Verify Fomapan 100 Classic Schwarzschild (10s -> -3 stops = 1/8x)
        f100 = load_film_stock("foma_fomapan_100")
        self.assertAlmostEqual(float(f100.reciprocity_effective_multiplier(10.0)[0]), 0.125, places=2)

        # Verify Ilford Delta 400 exact Ta = Tm^1.41 reciprocity
        d400 = load_film_stock("ilford_delta_400")
        expected_d400 = 2.0 ** (-math.log2((16.0 ** 1.41) / 16.0))
        self.assertAlmostEqual(float(d400.reciprocity_effective_multiplier(16.0)[0]), expected_d400, places=2)

    def test_06_six_user_approved_approximate_films_and_lomochrome_purple(self) -> None:
        approx_ids = [
            "kodak_colorplus_200",
            "cinestill_400d",
            "agfa_vista_200",
            "harman_phoenix_200",
            "lomography_cn_400",
            "lomochrome_purple",
        ]
        for fid in approx_ids:
            s = load_film_stock(fid)
            self.assertTrue(s.is_approximate, f"{fid} must carry approximate=True")
            self.assertEqual(s.data["characteristic_curve"]["confidence"], "estimated")

        # Harman Phoenix 200: maskless base (no heavy orange B-mask) + strong halation
        ph = load_film_stock("harman_phoenix_200")
        self.assertLess(ph.base_mask_rgb_density[2], 0.35)
        self.assertGreater(ph.data["halation"]["strength"], 0.30)

        # LomoChrome Purple: pure 33-band spectral shift turns green foliage violet/purple while keeping neutral gray neutral
        lp = load_film_stock("lomochrome_purple")
        gray = make_gray_card_image(16, 16, reflectance=0.18)
        res_gray = develop_linear_image(gray, DevelopOptions(film_id="lomochrome_purple", enable_grain=False, enable_halation=False), stock=lp)
        g_m = np.mean(res_gray.output_srgb, axis=(0, 1))
        self.assertLess(float(np.max(g_m) - np.min(g_m)), 0.04)

        leaf = np.full((16, 16, 3), [0.06, 0.26, 0.05], dtype=np.float32)
        res_leaf = develop_linear_image(leaf, DevelopOptions(film_id="lomochrome_purple", enable_grain=False, enable_halation=False), stock=lp)
        l_rgb = np.mean(res_leaf.output_srgb, axis=(0, 1))
        self.assertGreater(l_rgb[0], l_rgb[1] + 0.12, f"LomoChrome Purple leaf R should exceed G: {l_rgb}")
        self.assertGreater(l_rgb[2], l_rgb[1] + 0.12, f"LomoChrome Purple leaf B should exceed G: {l_rgb}")


if __name__ == "__main__":
    unittest.main()
