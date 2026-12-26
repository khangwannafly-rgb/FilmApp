#!/usr/bin/env python3
"""Static pre-flight verification script for FilmApp (Phases 0 through 5).

Runs cleanly on Windows (before pushing) and on GitHub Actions macOS runners (before xcodebuild)
using ONLY the Python 3 standard library.
"""

from __future__ import annotations

import hashlib
import json
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ERRORS: list[str] = []
WARNINGS: list[str] = []

EXPECTED_16_FILMS = {
    "kodak_portra_400",
    "kodak_gold_200",
    "kodak_trix_400",
    "kodak_portra_160",
    "kodak_portra_800",
    "kodak_ektar_100",
    "kodak_ultramax_400",
    "fujifilm_400",
    "cinestill_800t",
    "kodak_ektachrome_e100",
    "fuji_velvia_50",
    "fuji_provia_100f",
    "kodak_tmax_100",
    "kodak_tmax_400",
    "ilford_hp5_plus",
    "ilford_delta_3200",
}

EXPECTED_METAL_KERNELS = [
    "stage234_wb_optics_exposure",
    "stage5_halation_extract",
    "separable_gaussian_blur",
    "stage56_halation_spectral_emulsion",
    "stage7_grain_white_noise",
    "stage78_grain_and_output",
]


def check(condition: bool, message: str) -> None:
    if not condition:
        ERRORS.append(message)


def warn(message: str) -> None:
    WARNINGS.append(message)


def read_text(rel: str) -> str:
    p = ROOT / rel
    if not p.exists():
        ERRORS.append(f"Missing required file: {rel}")
        return ""
    return p.read_text(encoding="utf-8")


def check_docs_and_rules() -> None:
    required = [
        "AGENTS.md",
        "docs/SPEC.md",
        "docs/SETUP-WINDOWS.md",
        "docs/PHASE0-RESEARCH.md",
        "docs/DATASHEETS-AND-LICENSES.md",
        "project.yml",
        ".github/workflows/build-ios.yml",
        "ios/FilmApp/Info.plist",
        "ios/FilmApp/FilmApp-Bridging-Header.h",
        "ios/FilmApp/ObjCExceptionCatcher.h",
        "ios/FilmApp/ObjCExceptionCatcher.m",
        "ios/FilmApp/Engine/FilmPipelineShaders.metal",
        "ios/FilmApp/Engine/FilmProfileLoader.swift",
        "ios/FilmApp/Engine/MetalFilmEngine.swift",
        "ios/FilmApp/Engine/LabProcessor.swift",
        "ios/FilmApp/Engine/ColorCheckerCalibrator.swift",
        "ios/FilmApp/Core/MechanicalAudioHaptics.swift",
        "ios/FilmApp/Models/FilmRollStore.swift",
        "ios/FilmApp/Camera/AnalogCaptureController.swift",
        "ios/FilmApp/Camera/HardwareVolumeShutter.swift",
        "ios/FilmApp/Views/SLRCameraView.swift",
        "ios/FilmApp/Views/PointAndShootView.swift",
        "ios/FilmApp/Views/LabAndVaultView.swift",
        "ios/FilmApp/Views/CalibrationAndSelfTestView.swift",
        "ios/FilmApp/Resources/vi.lproj/Localizable.strings",
        "ios/FilmApp/Resources/en.lproj/Localizable.strings",
        "ios/FilmAppTests/FilmAppPhase0Tests.swift",
        "ios/FilmAppTests/FilmAppFullTests.swift",
        "tests/golden_reference_phase1.json",
    ]
    for rel in required:
        check((ROOT / rel).exists(), f"Missing required file: {rel}")

    prompt_path = ROOT / "prompt-antigravity-may-anh-film.md"
    spec_path = ROOT / "docs/SPEC.md"
    if prompt_path.exists() and spec_path.exists():
        h1 = hashlib.sha256(prompt_path.read_bytes()).hexdigest()
        h2 = hashlib.sha256(spec_path.read_bytes()).hexdigest()
        check(h1 == h2, "docs/SPEC.md does not match prompt-antigravity-may-anh-film.md byte-for-byte")

    agents = read_text("AGENTS.md")
    hard_rules = [
        "KHÔNG bịa số liệu phim. Không tìm hoặc không đọc được datasheet thì dừng lại hỏi tôi. Giá trị ước lượng phải gắn nhãn `estimated`.",
        "KHÔNG dùng LUT chỉnh bằng mắt rồi gọi là mô phỏng phim.",
        "KHÔNG chép code GPL (ví dụ spektrafilm, GPLv3) nếu tôi chưa đồng ý mở mã nguồn app. Trước khi dùng bất kỳ thư viện, profile, âm thanh nào, báo cho tôi giấy phép của nó.",
        "KHÔNG để nút giả, stub hay TODO mà báo là xong. KHÔNG nói \"chạy được\" khi chưa chạy.",
        "Âm thanh phải tự thu hoặc có giấy phép dùng được. Thiết kế thân máy phải là bản gốc, không sao chép logo hay kiểu dáng hãng.",
        "Không gửi ảnh ra khỏi điện thoại.",
    ]
    for rule in hard_rules:
        check(rule in agents, f"AGENTS.md missing verbatim Hard Rule: {rule}")


def check_project_and_ci() -> None:
    proj = read_text("project.yml")
    check("PRODUCT_BUNDLE_IDENTIFIER: com.khang.filmapp" in proj, "project.yml missing fixed Bundle ID com.khang.filmapp")
    check("INFOPLIST_FILE: ios/FilmApp/Info.plist" in proj, "project.yml missing INFOPLIST_FILE")
    check("SWIFT_OBJC_BRIDGING_HEADER: ios/FilmApp/FilmApp-Bridging-Header.h" in proj, "project.yml missing bridging header")
    check("CODE_SIGNING_REQUIRED: NO" in proj, "project.yml must disable required code signing for CI")
    check('DEVELOPMENT_TEAM: ""' in proj, "project.yml must keep DEVELOPMENT_TEAM empty")
    check("path: films" in proj, "project.yml must bundle films/ folder as resources")
    check("path: tests/golden_reference_phase1.json" in proj, "project.yml must bundle tests/golden_reference_phase1.json as resource")

    ci = read_text(".github/workflows/build-ios.yml")
    check("workflow_dispatch:" in ci, "GitHub Actions workflow must use workflow_dispatch")
    check("\n  push:" not in ci and "\n  pull_request:" not in ci, "GitHub Actions workflow must NOT auto-run on push/PR (saves macOS minutes)")
    check("CODE_SIGNING_ALLOWED=NO" in ci, "Release device build must pass CODE_SIGNING_ALLOWED=NO")
    check("FilmApp-unsigned.ipa" in ci, "Workflow must package FilmApp-unsigned.ipa")
    check("default.metallib" in ci, "Workflow must verify compiled default.metallib exists inside FilmApp.app")

    secret_patterns = [r"APPLE_ID", r"APPLE_PASSWORD", r"APP_SPECIFIC_PASSWORD", r"BEGIN PRIVATE KEY", r"p12"]
    for label, text in [("project.yml", proj), ("build-ios.yml", ci)]:
        for pat in secret_patterns:
            check(re.search(pat, text) is None, f"Potential secret/signing material ({pat}) found in {label}")


def check_info_plist() -> None:
    plist_path = ROOT / "ios/FilmApp/Info.plist"
    if not plist_path.exists():
        return
    try:
        with plist_path.open("rb") as f:
            data = plistlib.load(f)
    except Exception as exc:
        ERRORS.append(f"Invalid Info.plist XML: {exc}")
        return

    check(data.get("UIFileSharingEnabled") is True, "Info.plist must set UIFileSharingEnabled = true")
    check(data.get("LSSupportsOpeningDocumentsInPlace") is True, "Info.plist must set LSSupportsOpeningDocumentsInPlace = true")
    check(bool(data.get("NSCameraUsageDescription")), "Info.plist must define NSCameraUsageDescription")
    check(bool(data.get("NSPhotoLibraryAddUsageDescription")), "Info.plist must define NSPhotoLibraryAddUsageDescription")
    check(bool(data.get("NSMotionUsageDescription")), "Info.plist must define NSMotionUsageDescription")
    locs = data.get("CFBundleLocalizations", [])
    check("vi" in locs and "en" in locs, "Info.plist CFBundleLocalizations must include vi and en")


def parse_strings_file(path: Path) -> set[str]:
    text = path.read_text(encoding="utf-8")
    keys: set[str] = set()
    for line_no, raw_line in enumerate(text.splitlines(), 1):
        line = raw_line.strip()
        if not line or line.startswith("//"):
            continue
        m = re.match(r'^"([^"]+)"\s*=\s*"(.*)";$', line)
        if not m:
            ERRORS.append(f"Malformed Localizable.strings syntax at {path.relative_to(ROOT)}:{line_no}: {line}")
            continue
        keys.add(m.group(1))
    return keys


def strip_c_like_strings_and_comments(source: str) -> str:
    """Removes // and /* */ comments and string literals for balanced delimiter checking (Swift & Metal)."""
    out: list[str] = []
    i = 0
    n = len(source)
    in_line_comment = False
    block_comment_depth = 0
    in_string = False

    while i < n:
        ch = source[i]
        nxt = source[i + 1] if i + 1 < n else ""

        if in_line_comment:
            if ch == "\n":
                in_line_comment = False
                out.append("\n")
            i += 1
            continue

        if block_comment_depth > 0:
            if ch == "/" and nxt == "*":
                block_comment_depth += 1
                i += 2
            elif ch == "*" and nxt == "/":
                block_comment_depth -= 1
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
            continue

        if in_string:
            if ch == "\\":
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue

        if ch == "/" and nxt == "/":
            in_line_comment = True
            i += 2
            continue
        if ch == "/" and nxt == "*":
            block_comment_depth = 1
            i += 2
            continue
        if ch == '"':
            in_string = True
            i += 1
            continue

        out.append(ch)
        i += 1

    return "".join(out)


def check_balanced_delimiters(source: str, rel: str) -> None:
    cleaned = strip_c_like_strings_and_comments(source)
    stack: list[str] = []
    pairs = {")": "(", "]": "[", "}": "{"}
    for ch in cleaned:
        if ch in "([{":
            stack.append(ch)
        elif ch in ")]}":
            if not stack or stack[-1] != pairs[ch]:
                ERRORS.append(f"Unbalanced delimiter '{ch}' in {rel}")
                return
            stack.pop()
    if stack:
        ERRORS.append(f"Unclosed delimiters {stack} at EOF in {rel}")


def check_metal_and_uniform_parity() -> None:
    metal_rel = "ios/FilmApp/Engine/FilmPipelineShaders.metal"
    swift_rel = "ios/FilmApp/Engine/MetalFilmEngine.swift"
    metal_src = read_text(metal_rel)
    swift_src = read_text(swift_rel)
    if not metal_src or not swift_src:
        return

    check_balanced_delimiters(metal_src, metal_rel)
    for kname in EXPECTED_METAL_KERNELS:
        check(f"kernel void {kname}(" in metal_src, f"Metal shader missing kernel '{kname}'")
        check(f'"{kname}"' in swift_src, f"MetalFilmEngine.swift does not load kernel '{kname}'")

    # Verify exact 1:1 count of 16-byte SIMD fields between Metal FilmUniforms and Swift FilmUniformsGPU
    m_block = re.search(r"struct FilmUniforms\s*\{(.*?)\};", metal_src, re.S)
    s_block = re.search(r"struct FilmUniformsGPU\s*\{(.*?)\n\}", swift_src, re.S)
    check(m_block is not None and s_block is not None, "Could not locate FilmUniforms / FilmUniformsGPU struct blocks")
    if m_block and s_block:
        m_fields = re.findall(r"\b(?:float4|int4|uint4)\s+\w+;", m_block.group(1))
        s_fields = re.findall(r"\bvar\s+\w+\s*=\s*SIMD4<", s_block.group(1))
        check(
            len(m_fields) == len(s_fields) and len(m_fields) >= 24,
            f"FilmUniforms layout mismatch: Metal has {len(m_fields)} float4/int4/uint4 fields vs Swift {len(s_fields)}",
        )


def check_all_16_film_profiles_and_golden() -> None:
    films_dir = ROOT / "films"
    check(films_dir.exists(), "Missing films/ directory")
    json_files = sorted(films_dir.glob("*.json")) if films_dir.exists() else []
    found_ids: set[str] = set()
    valid_conf = {"datasheet", "measured", "estimated"}
    sourced_sections = [
        "iso_true", "color_balance_kelvin", "process", "supported_exposures",
        "characteristic_curve", "spectral_sensitivity", "spectral_dye_density",
        "granularity", "mtf", "reciprocity", "halation", "dir_couplers", "push_pull",
    ]
    for jf in json_files:
        try:
            data = json.loads(jf.read_text(encoding="utf-8"))
        except Exception as exc:
            ERRORS.append(f"Invalid JSON in films/{jf.name}: {exc}")
            continue
        fid = data.get("id", "")
        found_ids.add(fid)
        for sec in sourced_sections:
            blk = data.get(sec)
            check(isinstance(blk, dict) and bool(blk.get("source")) and blk.get("confidence") in valid_conf,
                  f"films/{jf.name} section '{sec}' missing valid source/confidence")
        logH = data.get("characteristic_curve", {}).get("logH", [])
        check(len(logH) >= 5 and all(logH[i] < logH[i + 1] for i in range(len(logH) - 1)),
              f"films/{jf.name} characteristic_curve.logH must have >=5 strictly increasing points")
        # Verify Swift Codable non-optional keys so iOS FilmProfileLibrary decodes every film JSON cleanly
        sdd = data.get("spectral_dye_density", {})
        check(all(k in sdd for k in ("wavelengths_nm", "dmin", "midscale_neutral", "base_mask_rgb_density")),
              f"films/{jf.name} spectral_dye_density missing Swift Codable key")
        gr = data.get("granularity", {})
        check("metric_type" in gr and isinstance(gr.get("model_params"), dict),
              f"films/{jf.name} granularity missing metric_type or model_params")
        hal = data.get("halation", {})
        check(all(k in hal for k in ("strength", "radius_mm_36x24", "tint_rgb")),
              f"films/{jf.name} halation missing Swift Codable key")
        dc = data.get("dir_couplers", {})
        check(all(k in dc for k in ("adjacency_strength", "adjacency_radius_mm")),
              f"films/{jf.name} dir_couplers missing Swift Codable key")

    check(EXPECTED_16_FILMS.issubset(found_ids), f"films/ missing core 16 stocks: {EXPECTED_16_FILMS - found_ids}")
    check(len(found_ids) >= 43, f"Expected >=43 film profiles (37 datasheet + 6 approximate) in films/, found {len(found_ids)}")

    # Verify data-driven lenses/*.json catalog (Section 2 & 3 of 6-features.md)
    lenses_dir = ROOT / "lenses"
    check(lenses_dir.exists(), "Missing lenses/ directory")
    lens_files = sorted(lenses_dir.glob("*.json")) if lenses_dir.exists() else []
    check(len(lens_files) >= 24, f"Expected >=24 data-driven lens JSONs (22 SLR + 2 PnS), found {len(lens_files)}")
    slr_count = 0
    for lf in lens_files:
        try:
            ldata = json.loads(lf.read_text(encoding="utf-8"))
        except Exception as exc:
            ERRORS.append(f"Invalid JSON in lenses/{lf.name}: {exc}")
            continue
        check(bool(ldata.get("id")) and bool(ldata.get("display_name")) and bool(ldata.get("brand")),
              f"lenses/{lf.name} missing id/display_name/brand")
        check(bool(ldata.get("specs_source")), f"lenses/{lf.name} missing specs_source citation")
        rend = ldata.get("rendering", {})
        check(isinstance(rend, dict) and rend.get("confidence") in valid_conf,
              f"lenses/{lf.name} rendering missing valid confidence label")
        if ldata.get("camera_category") == "slr":
            slr_count += 1
    check(slr_count >= 22, f"Expected >=22 SLR lenses in lenses/, found {slr_count}")
    proj_yml = read_text("project.yml")
    check("path: lenses" in proj_yml, "project.yml must bundle lenses/ folder as resources")
    check("path: filters" in proj_yml, "project.yml must bundle filters/ folder as resources")

    # Verify data-driven filters/*.json catalog (33-band physical optical filters)
    filters_dir = ROOT / "filters"
    check(filters_dir.exists(), "Missing filters/ directory")
    filter_files = sorted(filters_dir.glob("*.json")) if filters_dir.exists() else []
    check(len(filter_files) >= 8, f"Expected >=8 optical filter JSONs in filters/, found {len(filter_files)}")
    filter_valid_conf = {"official", "datasheet", "measured", "estimated"}
    for ff in filter_files:
        try:
            fdata = json.loads(ff.read_text(encoding="utf-8"))
        except Exception as exc:
            ERRORS.append(f"Invalid JSON in filters/{ff.name}: {exc}")
            continue
        for req_key in ("schema_version", "id", "code", "display_name", "category", "filter_factor_stops", "mired_shift", "swatch_hex", "description_vi", "description_en", "source", "spectral_transmittance"):
            check(req_key in fdata, f"filters/{ff.name} missing Swift Codable key '{req_key}'")
        st = fdata.get("spectral_transmittance", {})
        wl = st.get("wavelengths_nm", [])
        tr = st.get("transmittance", [])
        check(len(wl) == 33 and len(tr) == 33, f"filters/{ff.name} must have 33 spectral points (380..700nm)")
        check(st.get("confidence") in filter_valid_conf and bool(st.get("source")), f"filters/{ff.name} missing valid spectral source/confidence")
        check(all(0.0 <= float(v) <= 1.0 for v in tr), f"filters/{ff.name} transmittance must be within [0, 1]")

    golden_p = ROOT / "tests/golden_reference_phase1.json"
    if golden_p.exists():
        gdata = json.loads(golden_p.read_text(encoding="utf-8"))
        cases = gdata.get("cases", [])
        check(len(cases) >= 45, f"Expected >=45 golden reference cases (C-41, Tungsten, B&W, E-6 Slide), found {len(cases)}")


def check_localizations_and_swift() -> None:
    vi_path = ROOT / "ios/FilmApp/Resources/vi.lproj/Localizable.strings"
    en_path = ROOT / "ios/FilmApp/Resources/en.lproj/Localizable.strings"
    vi_keys = parse_strings_file(vi_path) if vi_path.exists() else set()
    en_keys = parse_strings_file(en_path) if en_path.exists() else set()

    check(vi_keys == en_keys, f"Localization key mismatch: vi-en={vi_keys - en_keys}, en-vi={en_keys - vi_keys}")

    swift_files = sorted((ROOT / "ios").rglob("*.swift"))
    check(len(swift_files) >= 20, f"Expected at least 20 Swift files across Phases 0-5, found {len(swift_files)}")

    import_rules = [
        (["ObservableObject", "@Published"], ["import Combine", "import SwiftUI"]),
        (["MTLTexture", "MTLDevice", "MTLComputePipelineState"], ["import Metal"]),
        (["simd_dot", "simd_double3x3", "SIMD4<"], ["import simd"]),
        (["PHPhotoLibrary"], ["import Photos"]),
        (["CMMotionManager"], ["import CoreMotion"]),
        (["CHHapticEngine"], ["import CoreHaptics"]),
        (["UNUserNotificationCenter"], ["import UserNotifications"]),
        (["AVCaptureSession", "AVAudioEngine"], ["import AVFoundation"]),
        (["MPVolumeView"], ["import MediaPlayer"]),
    ]

    used_loc_keys: set[str] = set()
    for sf in swift_files:
        rel = str(sf.relative_to(ROOT)).replace("\\", "/")
        src = sf.read_text(encoding="utf-8")

        for m in re.finditer(r'l10n\.string\("([^"]+)"\)', src):
            used_loc_keys.add(m.group(1))
        for m in re.finditer(r'localizationKey.*?"([^"]+)"', src):
            used_loc_keys.add(m.group(1))
        for key in re.findall(r'return\s+"((?:camera|mode)\.[a-z0-9_.]+)"', src):
            used_loc_keys.add(key)

        for tokens, required_imports in import_rules:
            if any(tok in src for tok in tokens):
                check(any(imp in src for imp in required_imports),
                      f"{rel} uses {tokens} without any of {required_imports}")

        for marker in ["TODO:", "FIXME:", 'fatalError("Not implemented")']:
            check(marker not in src, f"Forbidden stub marker '{marker}' found in {rel}")

        for forbidden_cam in ["builtInTripleCamera", "builtInDualCamera", "builtInDualWideCamera"]:
            check(forbidden_cam not in src, f"Forbidden virtual auto-switching camera '{forbidden_cam}' used in {rel}")

        check("ObjCExceptionCatcher.try" not in src, f"Invalid ObjC bridging call ObjCExceptionCatcher.try in {rel}")
        check("GPLv3" not in src and "spektrafilm" not in src, f"Forbidden GPL reference in {rel}")

        check_balanced_delimiters(src, rel)

    missing_vi = used_loc_keys - vi_keys
    missing_en = used_loc_keys - en_keys
    check(not missing_vi, f"Swift code references localization keys missing in vi.lproj: {sorted(missing_vi)}")
    check(not missing_en, f"Swift code references localization keys missing in en.lproj: {sorted(missing_en)}")

    storage_src = read_text("ios/FilmApp/Core/StorageManager.swift")
    for token in ["0xEDB88320", "0x04034B50", "0x02014B50", "0x06054B50"]:
        check(token in storage_src, f"StorageManager.swift missing expected PKZIP/CRC32 constant {token}")

    # Verify Direct Install Web Page (OTA manifest.plist + AltStore/SideStore source.json + Pages workflow)
    for rel in [
        "web/index.html", "web/styles.css", "web/app.js",
        "web/config.json", "web/manifest.plist", "web/source.json",
        "web/icon-512.png", "web/icon-57.png",
        ".github/workflows/deploy-pages.yml", "scripts/update_web_release.py", "docs/INSTALL-WEB.md",
    ]:
        check((ROOT / rel).exists(), f"Missing direct-install web file: {rel}")

    manifest_p = ROOT / "web/manifest.plist"
    if manifest_p.exists():
        try:
            with manifest_p.open("rb") as f:
                mdata = plistlib.load(f)
            meta = mdata["items"][0]["metadata"]
            check(meta.get("bundle-identifier") == "com.khang.filmapp", "web/manifest.plist bundle-identifier mismatch")
            check(meta.get("kind") == "software", "web/manifest.plist metadata.kind must be 'software'")
        except Exception as exc:
            ERRORS.append(f"Invalid web/manifest.plist: {exc}")

    source_p = ROOT / "web/source.json"
    if source_p.exists():
        try:
            sdata = json.loads(source_p.read_text(encoding="utf-8"))
            check(sdata.get("apps", [{}])[0].get("bundleIdentifier") == "com.khang.filmapp", "web/source.json bundleIdentifier mismatch")
        except Exception as exc:
            ERRORS.append(f"Invalid web/source.json: {exc}")

    pages_ci = read_text(".github/workflows/deploy-pages.yml")
    for pat in [r"APPLE_ID", r"APPLE_PASSWORD", r"BEGIN PRIVATE KEY", r"\.p12", r"\.mobileprovision"]:
        check(re.search(pat, pages_ci) is None, f"Potential secret/signing material ({pat}) found in deploy-pages.yml")


def main() -> int:
    check_docs_and_rules()
    check_project_and_ci()
    check_info_plist()
    check_metal_and_uniform_parity()
    check_all_16_film_profiles_and_golden()
    check_localizations_and_swift()

    print("=== FilmApp Full Static Verification (Phases 0-5) ===")
    if WARNINGS:
        for w in WARNINGS:
            print(f"[WARN] {w}")
    if ERRORS:
        for e in ERRORS:
            print(f"[FAIL] {e}")
        print(f"FAILED with {len(ERRORS)} error(s).")
        return 1

    print("[PASS] All Phases 0-5 + Feature Update v6 & v7 docs, 43 film JSONs (37 datasheet + 6 approx), 24 lens JSONs, 8 optical filter JSONs, golden vectors, Metal/Swift parity, Info.plist, CI, and localizations passed!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
