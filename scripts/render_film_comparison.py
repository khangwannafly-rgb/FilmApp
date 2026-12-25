"""Renders 4 film stocks side-by-side on the exact same linear reference scene for visual comparison
(per docs/spec/6-features.md Section 4: 'Add 4 per round, the most different looks first,
and render them on the same sample image for comparison').
"""

from __future__ import annotations

import argparse
from pathlib import Path
import sys

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from engine.pipeline import DevelopOptions, develop_linear_image
from engine.film_stock import load_film_stock


def build_reference_linear_scene(width: int = 720, height: int = 480) -> np.ndarray:
    """Deterministic linear scene-referred synthetic test frame:
    - Daylight sky gradient + specular sun highlight (> 2.5 linear, tests halation & shoulder!)
    - Neutral architectural facade, foliage green, skin-tone portrait spheres
    - Bottom 18% gray ramp + 6 primary/secondary reference patches
    """
    yy, xx = np.mgrid[0:height, 0:width].astype(np.float32)
    u = xx / max(width - 1, 1)
    v = yy / max(height - 1, 1)

    img = np.zeros((height, width, 3), dtype=np.float32)

    # Sky (top 55%)
    sky_mask = v < 0.55
    sky_t = np.clip(v / 0.55, 0.0, 1.0)
    sky_r = 0.09 + 0.34 * sky_t
    sky_g = 0.21 + 0.42 * sky_t
    sky_b = 0.52 + 0.36 * sky_t
    img[sky_mask, 0] = sky_r[sky_mask]
    img[sky_mask, 1] = sky_g[sky_mask]
    img[sky_mask, 2] = sky_b[sky_mask]

    # Ground / street (bottom 45%)
    gnd_mask = ~sky_mask
    gnd_t = np.clip((v - 0.55) / 0.45, 0.0, 1.0)
    img[gnd_mask, 0] = 0.14 - 0.08 * gnd_t[gnd_mask]
    img[gnd_mask, 1] = 0.14 - 0.08 * gnd_t[gnd_mask]
    img[gnd_mask, 2] = 0.15 - 0.08 * gnd_t[gnd_mask]

    # Specular street lamp / sun highlight (3.2 linear to exercise halation & highlight shoulder)
    d_sun = np.hypot((u - 0.78) * 1.5, v - 0.22)
    sun = np.exp(-((d_sun / 0.045) ** 2)) * 3.4
    img[..., 0] += sun * 1.05
    img[..., 1] += sun * 0.98
    img[..., 2] += sun * 0.85

    # Foliage mound (left-mid)
    d_tree = np.hypot((u - 0.22) * 1.3, (v - 0.50) * 1.6)
    tree = d_tree < 0.22
    shade = np.clip(1.0 - d_tree / 0.24, 0.15, 1.0)
    img[tree, 0] = 0.06 * shade[tree]
    img[tree, 1] = 0.22 * shade[tree]
    img[tree, 2] = 0.05 * shade[tree]

    # Warm sunlit skin-tone & terracotta spheres (center)
    for cx, cy, rad, col in [
        (0.48, 0.48, 0.11, (0.48, 0.26, 0.18)),  # light skin
        (0.62, 0.51, 0.09, (0.20, 0.11, 0.08)),  # deep skin
        (0.35, 0.54, 0.07, (0.52, 0.08, 0.06)),  # crimson red
    ]:
        dx = (u - cx) * (width / height)
        dy = v - cy
        dist = np.hypot(dx, dy)
        m = dist < rad
        nz = np.sqrt(np.maximum(0.0, 1.0 - (dist / rad) ** 2))
        light = np.clip(0.25 + 0.95 * np.maximum(0.0, -dx / rad * 0.4 - dy / rad * 0.5 + nz * 0.85), 0.05, 1.4)
        for c in range(3):
            img[m, c] = col[c] * light[m]

    # Bottom diagnostic bar: 7-step exposure ramp (-3..+3 stops around 0.18) + 6 color patches
    y0, y1 = int(height * 0.78), int(height * 0.88)
    for i, ev in enumerate([-3, -2, -1, 0, 1, 2, 3]):
        x0 = int(width * (0.04 + i * 0.065))
        x1 = int(width * (0.04 + (i + 1) * 0.065)) - 2
        val = 0.18 * (2.0 ** ev)
        img[y0:y1, x0:x1, :] = val

    patches = [
        (0.45, 0.06, 0.06),  # Red
        (0.07, 0.36, 0.08),  # Green
        (0.06, 0.14, 0.48),  # Blue
        (0.55, 0.44, 0.05),  # Yellow
        (0.07, 0.34, 0.42),  # Cyan
        (0.42, 0.09, 0.34),  # Magenta
    ]
    for i, col in enumerate(patches):
        x0 = int(width * (0.54 + i * 0.07))
        x1 = int(width * (0.54 + (i + 1) * 0.07)) - 2
        for c in range(3):
            img[y0:y1, x0:x1, c] = col[c]

    return img


def render_4_film_grid(film_ids: list[str], output_path: Path, scene_kelvin: float = 5500.0) -> Path:
    assert len(film_ids) >= 1
    linear = build_reference_linear_scene(600, 400)
    cols = 2
    rows = (len(film_ids) + 1) // 2
    cell_w, cell_h = 600, 400
    label_h = 40
    pad = 16
    canvas_w = cols * cell_w + (cols + 1) * pad
    canvas_h = rows * (cell_h + label_h) + (rows + 1) * pad
    canvas = Image.new("RGB", (canvas_w, canvas_h), (12, 12, 14))
    draw = ImageDraw.Draw(canvas)
    font = ImageFont.load_default()

    for idx, fid in enumerate(film_ids):
        stock = load_film_stock(fid)
        opts = DevelopOptions(
            film_id=fid,
            scene_kelvin=scene_kelvin,
            delta_stops=0.0,
            enable_optics=False,
            enable_halation=True,
            enable_mtf=True,
            enable_grain=True,
            grain_seed=100 + idx,
            output_mode="scan_warm" if stock.is_slide else "print",
        )
        res = develop_linear_image(linear, opts, stock=stock)
        rgb8 = np.clip(np.round(res.output_srgb * 255.0), 0, 255).astype(np.uint8)
        tile = Image.fromarray(rgb8, mode="RGB")

        r = idx // cols
        c = idx % cols
        ox = pad + c * (cell_w + pad)
        oy = pad + r * (cell_h + label_h + pad)
        canvas.paste(tile, (ox, oy))
        approx_tag = " [APPROXIMATE]" if stock.is_approximate else ""
        caption = f"{stock.display_name}  |  {stock.process}  |  ISO {int(stock.iso_true)}  |  {int(stock.color_balance_kelvin)}K{approx_tag}"
        draw.text((ox + 6, oy + cell_h + 12), caption, fill=(245, 158, 11), font=font)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(output_path, quality=92)
    return output_path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("film_ids", nargs="+")
    parser.add_argument("-o", "--output", required=True)
    parser.add_argument("--kelvin", type=float, default=5500.0)
    args = parser.parse_args()
    out = render_4_film_grid(args.film_ids, Path(args.output), scene_kelvin=args.kelvin)
    print(f"Saved comparison image: {out}")


if __name__ == "__main__":
    main()
