Phase: 0 (code & docs ready; waiting for GitHub Actions build + iPhone 13 Pro test)
Done:
- XcodeGen project.yml (fixed bundle ID com.filmapp.camera, iOS 16+, Swift 5, unsigned build)
- GitHub Actions .github/workflows/build-ios.yml (workflow_dispatch only, cached, core Swift tests, short error summary, unsigned IPA)
- Minimal Phase 0 iOS test app (ios/FilmApp/): Bayer RAW, 3-shot Bayer Bracket, ProRAW across UW/W/Tele + LiDAR+Wide, Probe All Cameras, Files export (UIFileSharingEnabled + UIDocumentPicker), persistent in-app log viewer/export, ObjCExceptionCatcher
- Verified official Kodak PDFs locally in docs/datasheets/ (gitignored): Portra 400 (E-4050), Gold 200 (E-7022), Tri-X 400 (F-4017)
- Wrote docs/SETUP-WINDOWS.md (vi) and docs/PHASE0-RESEARCH.md (CI quota ~193 macOS min/mo private, licenses, risks)
- Passed local static verification (scripts/verify_phase0.py); NOT yet compiled on macOS or run on iPhone 13 Pro
Next:
- User pushes to GitHub, runs workflow_dispatch, installs IPA via Sideloadly, runs device checklist (Probe All, 3-lens Bayer RAW, Bayer Bracket vs ProRAW, LiDAR+RAW), returns error summary or DNGs/logs/JSON
- After Phase 0 device sign-off: propose Phase 1 plan (Python reference engine)
Open issues:
- No macOS build verified yet; first Actions run will validate Swift/Obj-C compile and core tests
- LiDAR + Bayer RAW coexistence on iPhone 13 Pro to be confirmed empirically via Probe All & capture
- Datasheet gaps (DIR matrix, halation, long reciprocity) will be tagged "estimated" in Phase 1
