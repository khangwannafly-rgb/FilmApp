# Film camera app: iOS, iPhone 13 Pro. Dev on Windows, no Mac.
Realistic 35mm SLR + point-and-shoot simulator, not a filter app. Offline, no accounts, no ads, UI vi+en.

## Token budget
- Start: read docs/STATE.md, then only the spec files listed for the current phase in docs/spec/5-phases.md.
- Search before opening; read only needed lines; never scan the whole repo.
- Edit by diff; never print whole files or restate the spec.
- Reply in Vietnamese, about 10 lines max: done / how to test / blocked.
- Build errors: read the filtered error summary, never full xcodebuild logs.
- Extract each datasheet once into film JSON; don't reopen it.
- No browser testing, no unrequested refactors, docs or comments.
- After each task update docs/STATE.md (30 lines max).

## Hard rules
- Never invent film data. No readable datasheet: ask. Guesses are tagged "estimated".
- No eyeballed LUT passed off as simulation. No image overlays for grain or leaks.
- No GPL code (e.g. spektrafilm) without my OK. Report the license of any lib/model/sound/data before use.
- No stubs or fake buttons reported as done. Never say it works if not run; state what was tested on device.
- Original camera designs, no brand logos; sounds self-recorded or properly licensed. Photos never leave the phone. No Apple ID or secrets in repo/CI.
- Stop at the end of each phase and wait.
