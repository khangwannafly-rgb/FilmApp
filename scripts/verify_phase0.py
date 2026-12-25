import os
import plistlib
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
errors = []


def check(cond, msg):
    if not cond:
        errors.append(msg)


# 1. Required files exist
required_files = [
    "project.yml",
    ".gitignore",
    ".github/workflows/build-ios.yml",
    "docs/SETUP-WINDOWS.md",
    "docs/PHASE0-RESEARCH.md",
    "ios/FilmApp/Info.plist",
    "ios/FilmApp/FilmApp-Bridging-Header.h",
    "ios/FilmApp/ObjCExceptionCatcher.h",
    "ios/FilmApp/ObjCExceptionCatcher.m",
    "ios/FilmApp/FilmAppMain.swift",
    "ios/FilmApp/Core/CaptureModels.swift",
    "ios/FilmApp/Core/AppLogger.swift",
    "ios/FilmApp/Camera/CameraCaptureManager.swift",
    "ios/FilmApp/Camera/CameraPreviewView.swift",
    "ios/FilmApp/Views/CaptureView.swift",
    "ios/FilmApp/Views/CapturesListView.swift",
    "ios/FilmApp/Views/LogsView.swift",
    "ios/FilmAppTests/CaptureModelsTests.swift",
    "scripts/core_tests/main.swift",
]
for rel in required_files:
    check(os.path.isfile(os.path.join(ROOT, rel)), f"Missing required file: {rel}")

# 2. Info.plist validation
plist_path = os.path.join(ROOT, "ios/FilmApp/Info.plist")
if os.path.isfile(plist_path):
    with open(plist_path, "rb") as f:
        pl = plistlib.load(f)
    check(pl.get("UIFileSharingEnabled") is True, "Info.plist missing UIFileSharingEnabled=true")
    check(pl.get("LSSupportsOpeningDocumentsInPlace") is True, "Info.plist missing LSSupportsOpeningDocumentsInPlace=true")
    check(bool(pl.get("NSCameraUsageDescription")), "Info.plist missing NSCameraUsageDescription")

# 3. project.yml checks
proj = open(os.path.join(ROOT, "project.yml"), encoding="utf-8").read()
check("PRODUCT_BUNDLE_IDENTIFIER: com.filmapp.camera" in proj, "Fixed bundle ID missing in project.yml")
check("SWIFT_OBJC_BRIDGING_HEADER: ios/FilmApp/FilmApp-Bridging-Header.h" in proj, "Bridging header missing in project.yml")
check("INFOPLIST_FILE: ios/FilmApp/Info.plist" in proj, "INFOPLIST_FILE missing in project.yml")
check('GENERATE_INFOPLIST_FILE: "NO"' in proj, "GENERATE_INFOPLIST_FILE=NO missing for main target")
check('CODE_SIGNING_ALLOWED: "NO"' in proj, "CODE_SIGNING_ALLOWED=NO missing in project.yml")

# 4. Workflow checks
wf = open(os.path.join(ROOT, ".github/workflows/build-ios.yml"), encoding="utf-8").read()
check("workflow_dispatch:" in wf, "Workflow must use workflow_dispatch")
check("\n  push:" not in wf and "\n  pull_request:" not in wf, "Workflow must be workflow_dispatch only")
check("actions/cache@v4" in wf, "Workflow missing caching")
check("error-summary.txt" in wf, "Workflow missing filtered error summary")
check("FilmApp-Phase0-unsigned.ipa" in wf, "Workflow missing unsigned IPA packaging")
check("scripts/core_tests/main.swift" in wf, "Workflow missing core unit test execution")

# 5. Swift static sanity & no deprecated/forbidden patterns
swift_files = []
for dirpath, _, filenames in os.walk(os.path.join(ROOT, "ios")):
    for fn in filenames:
        if fn.endswith(".swift"):
            swift_files.append(os.path.join(dirpath, fn))
swift_files.append(os.path.join(ROOT, "scripts/core_tests/main.swift"))

for sf in swift_files:
    txt = open(sf, encoding="utf-8").read()
    rel = os.path.relpath(sf, ROOT)
    check(txt.count("{") == txt.count("}"), f"Unbalanced braces in {rel}")
    check("isHighResolutionPhotoEnabled" not in txt, f"Deprecated iOS 16 property in {rel}")
    check("executeBlock" not in txt, f"Stale ObjCExceptionCatcher selector in {rel}")

# 6. No secrets / Apple ID patterns in tracked code
secret_pat = re.compile(r"(APPLE_ID|APP_SPECIFIC_PASSWORD|@icloud\.com|@me\.com|-----BEGIN PRIVATE KEY)", re.I)
for rel in required_files:
    p = os.path.join(ROOT, rel)
    if os.path.isfile(p):
        txt = open(p, encoding="utf-8", errors="ignore").read()
        check(not secret_pat.search(txt), f"Potential secret/Apple ID found in {rel}")

# 7. Verify local Kodak datasheets downloaded
for pdf in ["e4050_portra_400.pdf", "E7022_Gold_200.pdf", "f4017_TriX.pdf"]:
    p = os.path.join(ROOT, "docs/datasheets", pdf)
    check(os.path.isfile(p) and open(p, "rb").read(5) == b"%PDF-", f"Missing or invalid PDF: {pdf}")

if errors:
    print("PHASE 0 VERIFICATION FAILED:")
    for e in errors:
        print(" -", e)
    sys.exit(1)

print(f"PHASE 0 VERIFICATION PASSED ({len(required_files)} files, {len(swift_files)} Swift files, 3 PDFs checked)")
