"""Complete 8-stage linear float32 reference film simulation pipeline (docs/spec/3-engine.md)."""

from __future__ import annotations

from dataclasses import dataclass, field
from typing import List, Optional, Sequence

import numpy as np

from .emulsion import (
    EmulsionConfig,
    apply_density_domain_grain,
    apply_film_mtf,
    apply_halation_exposure_domain,
    compute_emulsion_density,
)
from .exposure import (
    MeterReading,
    VirtualCameraSettings,
    apply_capture_underexposure_compensation,
    compute_delta_stops,
    compute_ev100,
    reciprocity_exposure_factor,
)
from .film_stock import FilmStock
from .io_utils import LoadedRawFrame
from .optics import OpticsConfig, apply_optics
from .output import OutputConfig, render_output
from .spectral import apply_fixed_film_white_balance


@dataclass
class ExposureFrameInput:
    """Single exposure contributing to a frame (supports multi-exposure summation in Step 4)."""

    frame: LoadedRawFrame
    meter: MeterReading
    virtual: VirtualCameraSettings
    depth_meters: Optional[np.ndarray] = None
    optics: OpticsConfig = field(default_factory=OpticsConfig)


@dataclass
class PipelineResult:
    """Full outputs & diagnostics from the 8-stage reference pipeline."""

    film_profile_id: str
    ev100_list: List[float]
    delta_stops_list: List[float]
    reciprocity_factors: List[float]
    exposure_rgb: np.ndarray        # Linear exposure after Step 5 (halation)
    density_clean: np.ndarray       # Density after Step 6 (H-D + DIR, before grain/MTF)
    density_final: np.ndarray       # Density after Step 7 (MTF + density-domain grain)
    output_linear_rgb: np.ndarray   # Step 8 linear RGB [0, 1]
    output_srgb: np.ndarray         # Step 8 sRGB [0, 1]


def develop_exposures(
    exposures: Sequence[ExposureFrameInput],
    film: FilmStock,
    emulsion_cfg: EmulsionConfig = EmulsionConfig(),
    output_cfg: OutputConfig = OutputConfig(),
    input_white_kelvin: float = 6504.0,
) -> PipelineResult:
    """Execute the exact 8-stage film simulation order from docs/spec/3-engine.md:

      1. Demosaic to scene-linear (provided in `ExposureFrameInput.frame.linear_rgb`)
      2. Fixed white balance to film balance (never auto)
      3. Optics (distortion, vignetting, bloom, flare, DOF, motion blur)
      4. Apply capture 2^k compensation, virtual exposure `delta`, and reciprocity;
         sum multiple exposures here in the linear exposure domain
      5. Halation in exposure domain
      6. Spectral upsampling, layer exposure, characteristic curves, DIR coupler
      7. MTF + grain in density domain, per layer, density-dependent, sized on 36x24mm frame
      8. Output: paper print curve or scan (warm/cool/neutral); slide skips printing; B&W contrast grade
    """
    if not exposures:
        raise ValueError("At least one exposure is required")

    h, w, _ = exposures[0].frame.linear_rgb.shape
    accum_exposure = np.zeros((h, w, 3), dtype=np.float32)

    ev100_list: List[float] = []
    delta_list: List[float] = []
    recip_list: List[float] = []
    recip_spec = film.param("reciprocity")

    for exp_in in exposures:
        # Step 1: scene-linear float32 (already demosaiced, no auto-bright)
        lin = exp_in.frame.linear_rgb.astype(np.float32, copy=False)
        if lin.shape != (h, w, 3):
            raise ValueError(f"All exposures in a multi-exposure must match shape {(h, w, 3)}, got {lin.shape}")

        # Step 2: fixed white balance to film balance (never auto)
        wb_lin = apply_fixed_film_white_balance(
            lin,
            film_balance_kelvin=film.color_balance_kelvin,
            input_white_kelvin=input_white_kelvin,
        )

        # Step 3: optics in scene-linear light
        opt_lin = apply_optics(wb_lin, exp_in.optics, depth_meters=exp_in.depth_meters)

        # Step 4: apply 2^k capture compensation, virtual exposure delta, reciprocity, and sum multi-exposures
        comp_lin = apply_capture_underexposure_compensation(
            opt_lin, exp_in.meter.capture_underexposure_stops
        )
        ev100 = compute_ev100(exp_in.meter.aperture_f, exp_in.meter.shutter_seconds, exp_in.meter.iso)
        delta = compute_delta_stops(exp_in.meter, exp_in.virtual, film.true_iso)
        recip_factor = reciprocity_exposure_factor(exp_in.virtual.shutter_seconds, recip_spec)

        scale = np.float32((2.0 ** delta) * recip_factor)
        accum_exposure += np.maximum(comp_lin * scale, np.float32(0.0))

        ev100_list.append(ev100)
        delta_list.append(delta)
        recip_list.append(recip_factor)

    # Step 5: halation in exposure domain
    if emulsion_cfg.enable_halation:
        exposure_after_hal = apply_halation_exposure_domain(
            accum_exposure, film, frame_width_mm=emulsion_cfg.frame_width_mm
        )
    else:
        exposure_after_hal = accum_exposure

    # Step 6: spectral upsampling -> layer exposure -> characteristic curves -> DIR coupler
    density_clean = compute_emulsion_density(exposure_after_hal, film, emulsion_cfg)

    # Step 7: MTF + density-domain grain sized on 36x24mm frame
    density_work = apply_film_mtf(density_clean, film, frame_width_mm=emulsion_cfg.frame_width_mm) if emulsion_cfg.enable_mtf else density_clean
    density_final = apply_density_domain_grain(density_work, film, emulsion_cfg)

    # Step 8: paper print / scanner / slide / B&W contrast output
    output_linear, output_srgb = render_output(density_final, film, output_cfg)

    return PipelineResult(
        film_profile_id=film.profile_id,
        ev100_list=ev100_list,
        delta_stops_list=delta_list,
        reciprocity_factors=recip_list,
        exposure_rgb=exposure_after_hal,
        density_clean=density_clean,
        density_final=density_final,
        output_linear_rgb=output_linear,
        output_srgb=output_srgb,
    )


def develop_single_frame(
    frame: LoadedRawFrame,
    film: FilmStock,
    meter: Optional[MeterReading] = None,
    virtual: Optional[VirtualCameraSettings] = None,
    optics: OpticsConfig = OpticsConfig(),
    emulsion_cfg: EmulsionConfig = EmulsionConfig(),
    output_cfg: OutputConfig = OutputConfig(),
    depth_meters: Optional[np.ndarray] = None,
    input_white_kelvin: float = 6504.0,
) -> PipelineResult:
    """Convenience wrapper for single-exposure development."""
    if meter is None:
        meter = MeterReading(
            aperture_f=frame.aperture_f or 1.5,
            shutter_seconds=frame.shutter_seconds or (1.0 / 125.0),
            iso=frame.iso or 100.0,
            capture_underexposure_stops=frame.capture_underexposure_stops,
        )
    if virtual is None:
        # Default virtual exposure matches meter at film's true ISO (delta = 0.0)
        ev100 = compute_ev100(meter.aperture_f, meter.shutter_seconds, meter.iso)
        v_aperture = 2.8
        ev_film = ev100 + float(np.log2(film.true_iso / 100.0))
        v_shutter = (v_aperture * v_aperture) / (2.0 ** ev_film)
        virtual = VirtualCameraSettings(aperture_f=v_aperture, shutter_seconds=v_shutter, iso_dial=film.true_iso)

    exp_in = ExposureFrameInput(
        frame=frame,
        meter=meter,
        virtual=virtual,
        depth_meters=depth_meters,
        optics=optics,
    )
    return develop_exposures(
        [exp_in],
        film=film,
        emulsion_cfg=emulsion_cfg,
        output_cfg=output_cfg,
        input_white_kelvin=input_white_kelvin,
    )
