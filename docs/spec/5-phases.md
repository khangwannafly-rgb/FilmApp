# Phases (read only the listed specs)
Start each phase with a short plan and wait for approval. End: tests, commit, summary (10 lines max, incl. what was tested on device), test checklist for me, stop.

0 [4-build, 3-engine: Capture] Prove the build: test app on my iPhone 13 Pro captures Bayer RAW from all 3 cameras and exports DNG to Files; try LiDAR depth with RAW. Find official datasheets for Portra 400, Gold 200, Tri-X 400; list risks. No other app code.
1 [2-film, 3-engine] Python reference engine on Windows using phase-0 DNGs, with tests. No UI.
2 [1-camera: Realism, SLR; 3-engine] Port to Metal and match the reference; capture + SLR.
3 [1-camera: Realism, Point-and-shoot]
4 [2-film: Lab] Lab and archive.
5 [as needed] Batch-2 films, calibration, sound and haptic polish.
