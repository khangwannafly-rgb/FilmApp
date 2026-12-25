Phase: 1 (complete on synthetic RAW; Phase-0 device DNG verification still pending)
Done:
- Phase 0: XcodeGen project.yml, Actions CI build-ios.yml, Phase-0 iOS test app, SETUP-WINDOWS.md, PHASE0-RESEARCH.md; pushed to https://github.com/khangwannafly-rgb/FilmApp (not yet built on macOS / tested on iPhone 13 Pro)
- Phase 1 film JSONs extracted once from official Kodak PDF vectors (films/): kodak_portra_400.json (E-4050, PGI 37), kodak_gold_200.json (E-7022, PGI 44), kodak_trix_400.json (F-4017, RMS 17, D-76 6/8/10/12m curves, reciprocity table); every param has source + confidence
- Phase 1 Python reference engine (engine/): exact EV100/delta/reciprocity/2^k, 8-stage float32 pipeline (rawpy DNG linear load, fixed film WB, optics, multi-exposure sum, exposure-domain halation, spectral upsampling + H-D curves + DIR + push/pull, MTF + 36x24mm density grain, RA-4 print / warm-cool scan / slide direct / B&W grades), 16-bit RGB TIFF + JPEG CLI
- Phase 1 tests (tests/test_engine_phase1.py): 13/13 PASS on Windows (18% gray <=0.1 density, -3..+5 stop sweep neg vs slide, 28mm vs 50mm 36x24mm grain invariance, 2x ISO dial = -1 stop, halation, optics, CLI) + golden_reference_phase1.json for Phase 2 Metal self-test
Next:
- Wait for user approval to move to Phase 2 (Metal port + SLR) OR test real Phase-0 iPhone 13 Pro DNGs via `python -m engine.cli --film films/kodak_portra_400.json --dng <path> --out-dir out`
Open issues:
- Phase 0 iOS app NOT yet compiled on GitHub Actions or tested on iPhone 13 Pro (no real DNGs or LiDAR+RAW probe report yet)
- Phase 1 tested on synthetic linear RAW/charts only (rawpy verified importable; real Apple DNG run pending Phase-0 captures)
- Gold 200 MTF, DIR matrices, halation, and C-41 push/pull shifts are tagged "estimated" in film JSONs
