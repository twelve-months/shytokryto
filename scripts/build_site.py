#!/usr/bin/env python3
# Copyright (c) 2026 twelve-months
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

"""Sync version metadata and dates into site/ or build a clean Pages output directory."""

from __future__ import annotations

import argparse
import datetime as dt
import pathlib
import re
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
SITE_DIR = ROOT / "site"
VERSION_FILE = ROOT / "VERSION"
SEMVER = r"\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.]+)?"

TEXT_TARGETS = ("index.html", "llms.txt", "llms-full.txt", "sitemap.xml")


def read_version() -> str:
    raw = VERSION_FILE.read_text(encoding="utf-8").strip()
    if not re.fullmatch(SEMVER, raw):
        raise ValueError(f"Invalid VERSION value: {raw!r}")
    return raw


def stamp_text(name: str, text: str, version: str, iso_date: str) -> str:
    """Replace anchored shytokryto version markers without touching mihomo/sing-box versions."""
    out = text
    out = re.sub(
        rf'(<meta\s+name="shytokryto-version"\s+content="){SEMVER}(")',
        rf"\g<1>{version}\g<2>",
        out,
    )
    out = re.sub(
        rf"(releases/download/v){SEMVER}(/shytokryto\.dmg)",
        rf"\g<1>{version}\g<2>",
        out,
    )
    out = re.sub(
        rf"(releases/tag/v){SEMVER}",
        rf"\g<1>{version}",
        out,
    )
    out = re.sub(
        rf'("softwareVersion":\s*"){SEMVER}(")',
        rf"\g<1>{version}\g<2>",
        out,
    )
    out = re.sub(
        rf'(<span[^>]*data-version="prefix"[^>]*>)v{SEMVER}(</span>)',
        rf"\g<1>v{version}\g<2>",
        out,
    )
    out = re.sub(
        rf"(v){SEMVER}(\s*·\s*macOS\s+15\+)",
        rf"\g<1>{version}\g<2>",
        out,
    )
    out = re.sub(
        rf"(PolyForm\s+Strict\s+1\.0\.0\s*·\s*v){SEMVER}",
        rf"\g<1>{version}",
        out,
    )
    if name in ("llms.txt", "llms-full.txt"):
        out = re.sub(
            rf"(\bCurrent version:\s*)v*{SEMVER}",
            rf"\g<1>v{version}",
            out,
        )
        out = re.sub(
            rf"(Latest release:\s*v){SEMVER}",
            rf"\g<1>{version}",
            out,
        )
    if name == "sitemap.xml":
        out = re.sub(
            r"(<lastmod>)\d{4}-\d{2}-\d{2}(</lastmod>)",
            rf"\g<1>{iso_date}\g<2>",
            out,
        )
    if name == "index.html":
        out = re.sub(
            r'("dateModified":\s*")\d{4}-\d{2}-\d{2}(")',
            rf"\g<1>{iso_date}\g<2>",
            out,
        )
    return out


def sync_dir(target_dir: pathlib.Path, version: str, iso_date: str) -> None:
    for fname in TEXT_TARGETS:
        fp = target_dir / fname
        if not fp.is_file():
            continue
        original = fp.read_text(encoding="utf-8")
        updated = stamp_text(fname, original, version, iso_date)
        if updated != original:
            fp.write_text(updated, encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description="Build/sync shytokryto Pages site with VERSION")
    parser.add_argument("--sync", action="store_true", help="Update site/ files in-place from VERSION")
    parser.add_argument("--out", help="Copy site/ to output directory and inject current VERSION")
    args = parser.parse_args()

    version = read_version()
    iso_date = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%d")

    if args.sync or not args.out:
        sync_dir(SITE_DIR, version, iso_date)
        print(f"[OK] Synced {SITE_DIR} -> v{version} ({iso_date})")

    if args.out:
        out_dir = pathlib.Path(args.out).resolve()
        if out_dir == SITE_DIR.resolve():
            sync_dir(out_dir, version, iso_date)
        else:
            if out_dir.exists():
                shutil.rmtree(out_dir)
            shutil.copytree(SITE_DIR, out_dir, ignore=shutil.ignore_patterns("AGENTS.md", ".DS_Store"))
            sync_dir(out_dir, version, iso_date)
        print(f"[OK] Built site output in {out_dir} (v{version})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
