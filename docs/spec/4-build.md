# Build from Windows
Code on Windows, push to GitHub, Actions macOS runner builds an unsigned IPA, I sign and install with Sideloadly.
- XcodeGen (project.yml); no step may need opening Xcode.
- Workflow: workflow_dispatch only, cached; batch fixes before building. Tell me the current free macOS minutes.
- Workflow publishes a short error summary (error: lines plus context); read only that.
- No Xcode debugger: in-app log screen with export, clear error messages.
- Free Apple ID expires in 7 days: keep the bundle ID so reinstalling keeps data; add roll backup export/import.
- Optional: try xtool on WSL; switch only if Metal shaders build and the app installs.
- Write docs/SETUP-WINDOWS.md in Vietnamese, step by step, for an iOS beginner.
