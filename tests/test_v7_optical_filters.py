"""Unit tests for v7 Upgrade: 33-Band Physical Optical Lens Filters & Spectral Conversion Parity."""

from __future__ import annotations

import unittest

import numpy as np

from engine.filters import list_optical_filters, load_optical_filter
from engine.pipeline import DevelopOptions, develop_linear_image


class TestOpticalFiltersV7(unittest.TestCase):
    def test_01_all_8_optical_filters_load_cleanly(self) -> None:
        filters = list_optical_filters()
        self.assertGreaterEqual(len(filters), 8)
        ids = {f.id for f in filters}
        expected = {
            "wratten_85b",
            "wratten_80a",
            "wratten_81a",
            "nd_09_3stop",
            "wratten_8_yellow",
            "wratten_21_orange",
            "wratten_25_red",
            "wratten_11_green",
        }
        self.assertTrue(expected.issubset(ids), f"Missing optical filters: {expected - ids}")
        for flt in filters:
            self.assertEqual(len(flt.wavelengths_nm), 33)
            self.assertEqual(len(flt.transmittance), 33)
            self.assertTrue(all(0.0 <= t <= 1.0 for t in flt.transmittance))
            self.assertGreater(flt.filter_factor_stops, 0.0)

    def test_02_nd_09_exact_3_stop_neutral_reduction(self) -> None:
        gray = np.full((8, 8, 3), 0.18, dtype=np.float32)
        ref = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_portra_400",
                delta_stops=0.0,
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        # Opening +3.0 EV with ND 0.9 (-3.0 EV) must restore neutral gray accurately
        nd_comp = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_portra_400",
                delta_stops=3.0,
                optical_filter_id="nd_09_3stop",
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        max_diff = float(np.max(np.abs(ref.output_srgb - nd_comp.output_srgb)))
        self.assertLess(max_diff, 0.005, f"ND 0.9 +3EV compensation mismatch: {max_diff}")

        # Without compensating (+0 EV), ND 0.9 must visibly darken the image by ~3 stops
        nd_uncomp = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_portra_400",
                delta_stops=0.0,
                optical_filter_id="nd_09_3stop",
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        self.assertLess(float(np.mean(nd_uncomp.output_srgb)), float(np.mean(ref.output_srgb)) - 0.15)

    def test_03_wratten_85b_neutralizes_tungsten_film_in_daylight(self) -> None:
        gray = np.full((8, 8, 3), 0.18, dtype=np.float32)
        no_flt = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_vision3_500t",
                scene_kelvin=5500.0,
                delta_stops=0.0,
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        with_85b = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_vision3_500t",
                scene_kelvin=5500.0,
                delta_stops=load_optical_filter("wratten_85b").filter_factor_stops,
                optical_filter_id="wratten_85b",
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        rgb0 = no_flt.output_srgb[0, 0]
        rgb85 = with_85b.output_srgb[0, 0]
        # Unfiltered 500T in daylight has heavy blue cast (B - R > 0.25)
        self.assertGreater(float(rgb0[2] - rgb0[0]), 0.25)
        # 85B collapses blue-red spread to near neutral (< 0.06) purely via 33-band spectral physics!
        self.assertLess(abs(float(rgb85[2] - rgb85[0])), 0.06)

    def test_04_wratten_80a_cools_daylight_film_under_tungsten(self) -> None:
        gray = np.full((8, 8, 3), 0.18, dtype=np.float32)
        no_flt = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_portra_400",
                scene_kelvin=3200.0,
                delta_stops=0.0,
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        with_80a = develop_linear_image(
            gray,
            DevelopOptions(
                film_id="kodak_portra_400",
                scene_kelvin=3200.0,
                delta_stops=load_optical_filter("wratten_80a").filter_factor_stops,
                optical_filter_id="wratten_80a",
                enable_grain=False,
                enable_halation=False,
                enable_mtf=False,
            ),
        )
        rgb0 = no_flt.output_srgb[0, 0]
        rgb80 = with_80a.output_srgb[0, 0]
        # Unfiltered Portra in 3200K is strongly orange (R - B > 0.20)
        self.assertGreater(float(rgb0[0] - rgb0[2]), 0.20)
        # 80A removes orange cast completely
        self.assertLess(abs(float(rgb80[0] - rgb80[2])), 0.12)

    def test_05_bw_contrast_filters_darkening_sky_and_lifting_foliage(self) -> None:
        sky = np.full((8, 8, 3), [0.06, 0.14, 0.42], dtype=np.float32)
        red = np.full((8, 8, 3), [0.42, 0.06, 0.05], dtype=np.float32)
        foliage = np.full((8, 8, 3), [0.07, 0.30, 0.06], dtype=np.float32)

        def run(img: np.ndarray, fid: str | None) -> float:
            stops = load_optical_filter(fid).filter_factor_stops if fid else 0.0
            res = develop_linear_image(
                img,
                DevelopOptions(
                    film_id="kodak_trix_400",
                    delta_stops=stops,
                    optical_filter_id=fid,
                    enable_grain=False,
                    enable_halation=False,
                    enable_mtf=False,
                ),
            )
            return float(np.mean(res.output_srgb))

        sky_none = run(sky, None)
        sky_y = run(sky, "wratten_8_yellow")
        sky_o = run(sky, "wratten_21_orange")
        sky_r = run(sky, "wratten_25_red")
        # Progressive darkening of blue sky: Clear > #8 Yellow > #21 Orange > #25 Red
        self.assertGreater(sky_none, sky_y)
        self.assertGreater(sky_y, sky_o)
        self.assertGreater(sky_o, sky_r)
        self.assertLess(sky_r, sky_none - 0.22)

        # Red object becomes brighter through #25 Red filter
        self.assertGreater(run(red, "wratten_25_red"), run(red, None) + 0.12)

        # #11 Green filter lifts foliage luminance relative to blue sky
        fol_g = run(foliage, "wratten_11_green")
        sky_g = run(sky, "wratten_11_green")
        self.assertGreater(fol_g - sky_g, run(foliage, None) - sky_none + 0.05)


if __name__ == "__main__":
    unittest.main()
