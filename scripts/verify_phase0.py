#!/usr/bin/env python3
"""Static pre-flight verification script for FilmApp Phase 0.

Runs cleanly on Windows (before pushing) and on GitHub Actions macOS runners (before xcodebuild)
using only the Python 3 standard library.
"""

from __future__ import annotations

import hashlib
import plistlib
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ERRORS: list[str] = []
WARNINGS: list[str] = []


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
        "project.yml",
        ".github/workflows/build-ios.yml",
        "ios/FilmApp/Info.plist",
        "ios/FilmApp/FilmApp-Bridging-Header.h",
        "ios/FilmApp/ObjCExceptionCatcher.h",
        "ios/FilmApp/ObjCExceptionCatcher.m",
        "ios/FilmApp/Resources/vi.lproj/Localizable.strings",
        "ios/FilmApp/Resources/en.lproj/Localizable.strings",
        "ios/FilmAppTests/FilmAppPhase0Tests.swift",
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

    ci = read_text(".github/workflows/build-ios.yml")
    check("workflow_dispatch:" in ci, "GitHub Actions workflow must use workflow_dispatch")
    check("\n  push:" not in ci and "\n  pull_request:" not in ci, "GitHub Actions workflow must NOT auto-run on push/PR (saves macOS minutes)")
    check("CODE_SIGNING_ALLOWED=NO" in ci, "Release device build must pass CODE_SIGNING_ALLOWED=NO")
    check("FilmApp-Phase0-unsigned.ipa" in ci, "Workflow must package FilmApp-Phase0-unsigned.ipa")

    # Secret scan across project.yml & CI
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


def strip_swift_strings_and_comments(source: str) -> str:
    """Removes comments and string literals to allow reliable delimiter balance checking."""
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


def check_localizations_and_swift() -> None:
    vi_path = ROOT / "ios/FilmApp/Resources/vi.lproj/Localizable.strings"
    en_path = ROOT / "ios/FilmApp/Resources/en.lproj/Localizable.strings"
    vi_keys = parse_strings_file(vi_path) if vi_path.exists() else set()
    en_keys = parse_strings_file(en_path) if en_path.exists() else set()

    check(vi_keys == en_keys, f"Localization key mismatch: vi-en={vi_keys - en_keys}, en-vi={en_keys - vi_keys}")

    swift_files = sorted((ROOT / "ios").rglob("*.swift"))
    check(len(swift_files) >= 10, f"Expected at least 10 Swift files in ios/, found {len(swift_files)}")

    used_loc_keys: set[str] = set()
    for sf in swift_files:
        rel = str(sf.relative_to(ROOT)).replace("\\", "/")
        src = sf.read_text(encoding="utf-8")

        # Check localization key references
        for m in re.finditer(r'l10n\.string\("([^"]+)"\)', src):
            used_loc_keys.add(m.group(1))
        for m in re.finditer(r'localizationKey.*?"([^"]+)"', src):
            used_loc_keys.add(m.group(1))
        for key in re.findall(r'return\s+"((?:camera|mode)\.[a-z0-9_.]+)"', src):
            used_loc_keys.add(key)

        # Check ObservableObject / @Published requires Combine or SwiftUI
        if ("ObservableObject" in src or "@Published" in src):
            has_combine = ("import Combine" in src) or ("import SwiftUI" in src)
            check(has_combine, f"{rel} uses ObservableObject/@Published without importing Combine or SwiftUI")

        # Hard Rule #4: No stubs/TODOs
        for marker in ["TODO:", "FIXME:", 'fatalError("Not implemented")']:
            check(marker not in src, f"Forbidden stub marker '{marker}' found in {rel}")

        # Forbidden auto-switching virtual multi-cameras (SPEC Section 4 & 7)
        for forbidden_cam in ["builtInTripleCamera", "builtInDualCamera", "builtInDualWideCamera"]:
            check(forbidden_cam not in src, f"Forbidden virtual auto-switching camera '{forbidden_cam}' used in {rel}")

        # Bridging call check
        check("ObjCExceptionCatcher.try" not in src, f"Invalid ObjC bridging call ObjCExceptionCatcher.try in {rel}")

        # Balanced delimiter check
        cleaned = strip_swift_strings_and_comments(src)
        stack: list[str] = []
        pairs = {")": "(", "]": "[", "}": "{"}
        for ch in cleaned:
            if ch in "([{":
                stack.append(ch)
            elif ch in ")]}":
                if not stack or stack[-1] != pairs[ch]:
                    ERRORS.append(f"Unbalanced delimiter '{ch}' in {rel}")
                    break
                stack.pop()
        if stack:
            ERRORS.append(f"Unclosed delimiters {stack} at EOF in {rel}")

    missing_vi = used_loc_keys - vi_keys
    missing_en = used_loc_keys - en_keys
    check(not missing_vi, f"Swift code references localization keys missing in vi.lproj: {sorted(missing_vi)}")
    check(not missing_en, f"Swift code references localization keys missing in en.lproj: {sorted(missing_en)}")

    # Verify ZIP archive signatures and CRC polynomial in StorageManager.swift
    storage_src = read_text("ios/FilmApp/Core/StorageManager.swift")
    for token in ["0xEDB88320", "0x04034B50", "0x02014B50", "0x06054B50"]:
        check(token in storage_src, f"StorageManager.swift missing expected PKZIP/CRC32 constant {token}")


def main() -> int:
    check_docs_and_rules()
    check_project_and_ci()
    check_info_plist()
    check_localizations_and_swift()

    print("=== FilmApp Phase 0 Static Verification ===")
    if WARNINGS:
        for w in WARNINGS:
            print(f"[WARN] {w}")
    if ERRORS:
        for e in ERRORS:
            print(f"[FAIL] {e}")
        print(f"FAILED with {len(ERRORS)} error(s).")
        return 1

    print("[PASS] All Phase 0 docs, project.yml, CI, Info.plist, localizations, and Swift checks passed!")
    return 0


if __name__ == "__main__":
    sys.exit(main())
