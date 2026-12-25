# Engine
## Capture
Bayer RAW from a physical camera; avoid computational processing. Expose a bit under the meter to protect highlights; bracket and merge high contrast. Flash: phone flash, color-corrected to xenon. No RAW: warn about lower quality. ProRAW is not default (compare with Bayer bracket in phase 0).
LiDAR for focus distance (split image, P&S AF) and near DOF if it works alongside RAW; otherwise Core ML depth (e.g. Depth Anything V2 Small, check license).

## Virtual exposure (must be exact)
EV100 = log2(Nd^2/td) - log2(ISOd/100)
delta = EV100 + log2(ISOfilm/100) - log2(N^2/t)
Nd, td, ISOd = settings the phone meter calls correct (if captured k stops under, first multiply RAW by 2^k). N, t = virtual camera. delta > 0 = overexposed. ISOfilm = true speed of the loaded film; the ISO dial only affects the meter.

## Order (linear, float16+, Metal, tiled)
1 demosaic to scene-linear
2 white balance fixed to film balance, never auto
3 distortion, vignetting, bloom, flare, DOF, motion blur (multi-frame + gyro at slow speeds)
4 apply delta and reciprocity; sum multiple exposures here
5 halation, in exposure domain
6 spectral upsampling, layer exposure, characteristic curves, DIR coupler interaction
7 grain in density domain, per layer, density-dependent, sized on the 36x24mm frame, not in pixels
8 output: paper print curve or scan (warm/cool); slide skips printing; B&W selectable paper contrast
Dust and light leaks off unless caused (back opened) or enabled.

## Acceptance
- Correctly exposed 18% gray matches datasheet density within 0.1
- Sweep -3..+5 stops: negatives hold highlights, slides clip early, following each curve
- 28mm and 50mm shots have the same grain size relative to the frame
- Doubling the ISO dial and following the meter gives exactly 1 stop under
- Metal output matches the Python reference (in-app self-test)
- Calibration mode: my phone RAW + real film scan of the same ColorChecker scene; fit, report dE2000 before/after
- A 36-frame roll works from loading to export; killing the app loses nothing
- Viewfinder 60fps; report development time per frame on device
