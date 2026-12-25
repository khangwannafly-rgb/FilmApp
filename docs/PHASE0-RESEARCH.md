# Phase 0 Research: Datasheets, CI Quota, Licenses & Risks

## 1. GitHub Actions Free macOS Minutes (Verified)
- **GitHub Free (Private repo):** \$12 USD/month included compute allowance.
  - Standard 2-core Linux: \$0.006/min (~2,000 min/month).
  - Standard macOS (`macos-15`, Apple Silicon): **\$0.062/min** (~10.3x Linux) -> **~193 macOS minutes/month**, rounded up to the nearest whole minute per job.
- **Public repo:** Standard GitHub-hosted runners (including `macos-15`) are **free**.
- **CI setup in this repo:** `.github/workflows/build-ios.yml` runs on `workflow_dispatch` only, caches Homebrew + `DerivedData`, runs pure-Swift unit tests before `xcodebuild`, publishes a filtered error summary (`error-summary.txt` + Job Summary), and outputs `FilmApp-Phase0-unsigned.ipa`.

## 2. Official Kodak Datasheets (Batch 1)
All three official Kodak Alaris / Kodak Moments PDFs were located, verified (`HTTP 200`, `%PDF-1.5`), and downloaded locally to `docs/datasheets/` (gitignored to avoid redistributing copyrighted vendor PDFs). Full curve digitization is deferred to Phase 1 (read once -> film JSON).

| Film | Pub No. | Official URL | Local file (`docs/datasheets/`) | Size / Pages | SHA-256 (prefix) |
|---|---|---|---|---|---|
| Kodak Portra 400 | E-4050 | https://business.kodakmoments.com/sites/default/files/files/resources/e4050_portra_400.pdf | `e4050_portra_400.pdf` | 262,115 B / ~4 p | `e83ac6775d37832a` |
| Kodak Gold 200 | E-7022 | https://business.kodakmoments.com/sites/default/files/files/resources/E7022_Gold_200.pdf | `E7022_Gold_200.pdf` | 244,442 B / ~5 p | `9f19012f258b5e61` |
| Kodak Tri-X 400 | F-4017 | https://business.kodakmoments.com/sites/default/files/files/resources/f4017_TriX.pdf | `f4017_TriX.pdf` | 559,481 B / ~9 p | `51d738f4f996c987` |

## 3. Licenses Report (Before Use)
- **Phase 0 iOS App:** Zero third-party libraries (Apple system frameworks only: SwiftUI, UIKit, AVFoundation, CoreMedia, CoreVideo, ImageIO).
- **CI / Build Tooling:** XcodeGen (**MIT**), `actions/checkout@v4` (**MIT**), `actions/cache@v4` (**MIT**), `actions/upload-artifact@v4` (**MIT**).
- **Candidate Core ML Depth Fallback (Phase 2+, only if LiDAR+RAW fails):** **Depth Anything V2 Small** is **Apache 2.0** (free for commercial/offline use). *Warning:* Base/Large/Giant variants are **CC-BY-NC-4.0** and must NOT be used.
- **Kodak Datasheets:** Copyrighted Kodak Alaris technical publications; kept local/gitignored and used strictly as physical curve references.

## 4. Technical Risk Register

| # | Risk | Likelihood | Impact | Phase 0 Verification / Mitigation |
|---|---|---|---|---|
| R1 | **LiDAR depth + Bayer RAW conflict:** Apple AVFoundation typically disables `isDepthDataDeliverySupported` on individual physical cameras and rejects `isDepthDataDeliveryEnabled = true` on RAW photo settings; `builtInLiDARDepthCamera` may also omit Bayer RAW formats. | High | Medium | App probes all 4 device types (`Probe All`), tests both embedded `photoSettings.isDepthDataDeliveryEnabled` (protected by `ObjCExceptionCatcher`) and simultaneous `AVCaptureDepthDataOutput` streaming on `builtInLiDARDepthCamera`. If both fail with Bayer RAW, fallback in Phase 2 is either fast pre-shutter LiDAR read or Core ML **Depth Anything V2 Small** (Apache 2.0). |
| R2 | **Ultra Wide / Telephoto Bayer RAW limitations:** Some iPhone 13 Pro lenses or presets may expose different Bayer pixel formats or restrict `maxBracketedCapturePhotoCount` (e.g., 0 or <= 3). | Medium | High | `Probe All` logs exact `availableRawPhotoPixelFormatTypes` (Bayer vs ProRAW), `maxPhotoDimensions`, and `maxBracketedCapturePhotoCount` per lens on device. |
| R3 | **Bayer Bracket vs Apple ProRAW trade-off:** ProRAW bakes in Apple Deep Fusion/Smart HDR tone mapping (non-linear / computational), whereas Bayer manual bracketing risks motion ghosting handheld. | Medium | Medium | Phase 0 captures both 3-shot Bayer Bracket (`-2, 0, +1 EV`) and Apple ProRAW of the same high-contrast scene to compare in Phase 1 Python engine. |
| R4 | **No Mac / No Xcode Debugger:** Swift/Obj-C compile errors can only be caught on GitHub Actions; AVFoundation `NSException` crashes would be silent on device. | High | Medium | Fixed `SWIFT_VERSION: 5.0`, `ObjCExceptionCatcher` wraps risky AVFoundation calls, persistent in-app log viewer + `.log.txt` export, and Actions publishes a filtered `error-summary.txt`. |
| R5 | **Free Apple ID 7-day expiry:** Sideloaded app stops opening every 7 days. | Certain | Medium | Fixed Bundle ID `com.filmapp.camera` in `project.yml` so Sideloadly re-signing preserves container data; roll backup export/import planned for Phase 4. |
| R6 | **Datasheet data gaps for simulation:** Kodak PDFs publish Status M characteristic curves, spectral sensitivity/dye density, MTF, and diffuse RMS granularity, but do NOT publish DIR coupler interimage matrices, halation scatter kernels, or complete long-exposure reciprocity tables (Portra 400 notes "no adjustment" up to 1s; Gold 200 / Tri-X need verification). | High | Medium | Extract only published curves in Phase 1; tag any unpublished parameters (`DIR` matrix, halation parameters, >1s reciprocity if absent) explicitly as `"estimated"` and refine via ColorChecker calibration in Phase 5. |
| R7 | **GitHub Free macOS minute budget (~193 min/mo private):** Frequent builds could exhaust quota. | Medium | Low | `workflow_dispatch` only, Homebrew + DerivedData caching, batch fixes before triggering builds. |
