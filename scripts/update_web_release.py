#!/usr/bin/env python3
"""Synchronizes web/config.json, web/manifest.plist, and web/source.json with a new .ipa release URL.

Usage examples:
  # Update AltStore / SideStore / Sideloadly unsigned .ipa link & exact byte size:
  python scripts/update_web_release.py --version 1.0.1 --build 2 --unsigned-url https://github.com/khangwannafly-rgb/FilmApp/releases/download/v1.0.1/FilmApp-unsigned.ipa --size 14250112

  # Update Safari OTA (itms-services://) Ad-Hoc self-signed .ipa link:
  python scripts/update_web_release.py --signed-url https://github.com/khangwannafly-rgb/FilmApp/releases/download/v1.0.1/FilmApp-adhoc-signed.ipa
"""

from __future__ import annotations

import argparse
import datetime
import json
import plistlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WEB_DIR = ROOT / "web"


def main() -> int:
    parser = argparse.ArgumentParser(description="Update FilmApp web install metadata (config, manifest.plist, source.json)")
    parser.add_argument("--version", help="Marketing version (e.g. 1.0.0)")
    parser.add_argument("--build", help="Build number (e.g. 2)")
    parser.add_argument("--unsigned-url", help="HTTPS URL to FilmApp-unsigned.ipa (for AltStore/SideStore/Sideloadly)")
    parser.add_argument("--signed-url", help="HTTPS URL to your own Ad-Hoc signed .ipa (for Safari OTA itms-services://)")
    parser.add_argument("--size", type=int, help="Exact .ipa file size in bytes (optional)")
    parser.add_argument("--notes", help="Release notes summary (optional)")
    args = parser.parse_args()

    cfg_path = WEB_DIR / "config.json"
    manifest_path = WEB_DIR / "manifest.plist"
    source_path = WEB_DIR / "source.json"

    cfg = json.loads(cfg_path.read_text(encoding="utf-8"))
    with manifest_path.open("rb") as f:
        manifest = plistlib.load(f)
    source = json.loads(source_path.read_text(encoding="utf-8"))

    today = datetime.date.today().isoformat()
    if args.version:
        cfg["version"] = args.version
    if args.build:
        cfg["build"] = args.build
    if args.unsigned_url is not None:
        cfg["unsignedIpaUrl"] = args.unsigned_url.strip()
    if args.signed_url is not None:
        cfg["signedAdHocIpaUrl"] = args.signed_url.strip()
    if args.size is not None and args.size >= 0:
        cfg["ipaSizeBytes"] = args.size
    cfg["releaseDate"] = today

    # Sync manifest.plist (Apple OTA itms-services://)
    item = manifest["items"][0]
    item["metadata"]["bundle-version"] = cfg["version"]
    if cfg.get("signedAdHocIpaUrl"):
        for asset in item["assets"]:
            if asset.get("kind") == "software-package":
                asset["url"] = cfg["signedAdHocIpaUrl"]

    # Sync source.json (AltStore / SideStore)
    app = source["apps"][0]
    ver_entry = app["versions"][0]
    ver_entry["version"] = cfg["version"]
    ver_entry["buildVersion"] = cfg["build"]
    ver_entry["date"] = today
    if cfg.get("unsignedIpaUrl"):
        ver_entry["downloadURL"] = cfg["unsignedIpaUrl"]
    if cfg.get("ipaSizeBytes", 0) > 0:
        ver_entry["size"] = cfg["ipaSizeBytes"]
    if args.notes:
        ver_entry["localizedDescription"] = args.notes

    cfg_path.write_text(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    with manifest_path.open("wb") as f:
        plistlib.dump(manifest, f, sort_keys=True)
    source_path.write_text(json.dumps(source, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")

    print(f"Updated web/config.json, web/manifest.plist, web/source.json -> v{cfg['version']} (build {cfg['build']})")
    print(f"  AltStore/SideStore IPA: {cfg['unsignedIpaUrl']}")
    print(f"  Safari OTA Signed IPA : {cfg['signedAdHocIpaUrl'] or '(not configured yet)'}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
