#!/usr/bin/env python3
# Copyright (C) 2026 The FydeOS Authors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
"""Refresh the ARC properties under <board>/usr/share/arc/properties/ from
an AOSP build's out/ directory.

Usage:
    update_props.py <aosp_dir> <source_board> <target_board>

Example:
    update_props.py ~/aosp11 fydroid-rt_arm64 arm64

The source board is the AOSP product name (the directory under
out/target/product/). The target board is the CrOS board directory
sitting alongside this script (e.g. arm64, amd64, fydetab) — its
usr/share/arc/properties/ directory is what gets overwritten.

The known prop layout (CrOS file -> AOSP source path) is hardcoded
in PROP_MAPPING; extend it there if a new *.prop is added.
"""

from __future__ import annotations

import argparse
import json
import shutil
import sys
from pathlib import Path

# features.json lives at <target_board>/etc/arc/features.json. Each
# board has its own copy. The script's own directory holds a template
# features.json that we drop into the board if it has no etc/arc/
# directory yet.
FEATURES_JSON_RELPATH = Path("etc/arc/features.json")

# Map of <CrOS file under usr/share/arc/properties/> ->
# <relative path under out/target/product/<board>/>.
PROP_MAPPING = {
    "default.prop":          "root/default.prop",
    "build.prop":             "system/build.prop",
    "vendor_build.prop":     "vendor/build.prop",
    "product_build.prop":    "system/product/build.prop",
    "system_ext_build.prop": "system/system_ext/build.prop",
    "odm_build.prop":        "vendor/odm/etc/build.prop",
}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    parser.add_argument(
        "aosp_dir",
        type=Path,
        help="Path to the AOSP source root (parent of out/).",
    )
    parser.add_argument(
        "source_board",
        help="AOSP product name (directory under out/target/product/).",
    )
    parser.add_argument(
        "target_board",
        help="CrOS board directory beside this script (e.g. arm64).",
    )
    return parser.parse_args()


def parse_prop_file(path: Path) -> dict[str, str]:
    """Parse an Android build.prop-style file into a key->value dict.

    Skips blank lines and `#`-prefixed comments. Strips whitespace
    around both key and value. Later occurrences of the same key
    overwrite earlier ones (matches Android's build-prop behavior).
    """
    props: dict[str, str] = {}
    if not path.is_file():
        return props
    for line in path.read_text(encoding="utf-8").splitlines():
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if "=" not in stripped:
            continue
        key, _, value = stripped.partition("=")
        props[key.strip()] = value.strip()
    return props


def update_features_json(
    target_board_root: Path,
    script_dir: Path,
    aosp_props: dict[str, str],
) -> None:
    """Refresh <board>/etc/arc/features.json's `properties` field.

    If the etc/arc/ directory or features.json file doesn't exist on
    this board yet, create the directory and seed it from the
    template features.json in the script's own directory.

    For each key already present in features.json's `properties`,
    overwrite its value with the matching one from `aosp_props` if
    one exists. Keys present only in features.json (CrOS-side
    defaults like dalvik.vm.heapsize) are left alone; keys present
    only in build.prop are not added.
    """
    features = target_board_root / FEATURES_JSON_RELPATH
    template = script_dir / "features.json"

    if not features.is_file():
        features.parent.mkdir(parents=True, exist_ok=True)
        if not template.is_file():
            print(
                f"error: missing template features.json: {template}",
                file=sys.stderr,
            )
            raise FileNotFoundError(template)
        shutil.copy2(template, features)
        print(f"  NEW   {features.relative_to(target_board_root)}  "
              f"(seeded from template)")

    data = json.loads(features.read_text(encoding="utf-8"))
    properties = data.get("properties", {})

    changed = 0
    for key in properties:
        new_value = aosp_props.get(key)
        if new_value is not None and properties[key] != new_value:
            properties[key] = new_value
            changed += 1

    data["properties"] = properties
    # Match the existing (single-line, no-space) JSON style so the
    # diff stays small and the line count doesn't explode.
    features.write_text(
        json.dumps(data, separators=(",", ":")), encoding="utf-8"
    )
    print(f"  OK    {features.relative_to(target_board_root)}  "
          f"[properties updated: {changed}/{len(properties)}]")


def normalize_fingerprint_brand(prop_path: Path) -> int:
    """Rewrite `<key>.fingerprint=Fyde/...` to `<key>.fingerprint=google/...`.

    OpenGApps' installer checks the brand portion of ro.build.fingerprint
    (the slash-separated prefix). AOSP picks up our BUILD_BRAND as `Fyde`,
    which OpenGApps rejects. Replace only the brand prefix; the rest of
    the fingerprint (product/device/version/build-id/build-tags) is left
    intact so it still uniquely identifies this build.

    Returns the number of lines rewritten.
    """
    text = prop_path.read_text(encoding="utf-8")
    count = text.count("fingerprint=Fyde/")
    if count == 0:
        return 0
    prop_path.write_text(
        text.replace("fingerprint=Fyde/", "fingerprint=google/"),
        encoding="utf-8",
    )
    return count


def synthesize_build_fingerprint(build_prop: Path) -> bool:
    """Append `ro.build.fingerprint=<value>` to build.prop if missing.

    AOSP 11 only emits partition-prefixed keys (ro.system.build.fingerprint,
    ro.vendor.build.fingerprint, ...); init derives the bare
    ro.build.fingerprint at runtime. CrOS arc-setup reads the static
    prop files BEFORE the container starts, and DCHECKs hard if
    ro.build.fingerprint is missing:

      arc_setup.cc:2897 Check failed: system_properties_.end() != it.
        Failed to read property: ro.build.fingerprint

    Mirror ro.system.build.fingerprint into ro.build.fingerprint in the
    deployed build.prop so arc-setup is satisfied. Returns True if a
    line was added, False if the file already had ro.build.fingerprint
    or didn't have ro.system.build.fingerprint to copy from.
    """
    text = build_prop.read_text(encoding="utf-8")
    has_bare = False
    system_fp_value = None
    for line in text.splitlines():
        if line.startswith("ro.build.fingerprint="):
            has_bare = True
            break
        if line.startswith("ro.system.build.fingerprint="):
            system_fp_value = line.split("=", 1)[1]
    if has_bare or system_fp_value is None:
        return False
    if not text.endswith("\n"):
        text += "\n"
    text += f"ro.build.fingerprint={system_fp_value}\n"
    build_prop.write_text(text, encoding="utf-8")
    return True


def copy_one(src: Path, dst: Path, src_root: Path) -> None:
    """Copy src to dst with metadata; print a short status line.

    src_root is used only to make the printed source path relative
    (and therefore short and consistent across files at different
    depths inside the AOSP product directory).
    """
    if not src.is_file():
        print(f"  MISS  {src}  (no such file in AOSP out)", file=sys.stderr)
        raise FileNotFoundError(src)
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, dst)

    # build.prop only: synthesize ro.build.fingerprint if absent.
    suffix = ""
    if dst.name == "build.prop" and synthesize_build_fingerprint(dst):
        suffix = "  [+ro.build.fingerprint]"

    # Every *.prop: rewrite fingerprint brand `Fyde` -> `google` for OpenGApps.
    rewritten = normalize_fingerprint_brand(dst)
    if rewritten:
        suffix += f"  [fingerprint brand x{rewritten}]"

    print(f"  OK    {dst.name:<24}  <-  {src.relative_to(src_root)}{suffix}")


def main() -> int:
    args = parse_args()

    aosp_dir = args.aosp_dir.expanduser().resolve()
    if not aosp_dir.is_dir():
        print(f"error: AOSP dir not found: {aosp_dir}", file=sys.stderr)
        return 2

    aosp_product_dir = aosp_dir / "out" / "target" / "product" / args.source_board
    if not aosp_product_dir.is_dir():
        print(
            f"error: AOSP product dir not found: {aosp_product_dir}\n"
            f"       (did you build {args.source_board} yet?)",
            file=sys.stderr,
        )
        return 2

    script_dir = Path(__file__).resolve().parent
    target_board_root = script_dir / args.target_board
    target_dir = target_board_root / "usr" / "share" / "arc" / "properties"
    new_board = not target_dir.is_dir()
    target_dir.mkdir(parents=True, exist_ok=True)

    print(f"AOSP   : {aosp_product_dir}")
    print(f"target : {target_dir}{'  (created)' if new_board else ''}")
    print()

    failed = []
    aosp_props: dict[str, str] = {}
    for cros_name, aosp_rel in PROP_MAPPING.items():
        src = aosp_product_dir / aosp_rel
        dst = target_dir / cros_name
        try:
            copy_one(src, dst, aosp_product_dir)
        except FileNotFoundError:
            failed.append(cros_name)
            continue
        # Read the DEPLOYED file (post-transform) so features.json picks
        # up synthesized / rewritten values, not the raw AOSP source.
        aosp_props.update(parse_prop_file(dst))

    if failed:
        print(
            f"\n{len(failed)} file(s) missing from AOSP build: "
            + ", ".join(failed),
            file=sys.stderr,
        )
        return 1

    print()
    try:
        update_features_json(target_board_root, script_dir, aosp_props)
    except FileNotFoundError:
        return 1

    print(
        f"\nUpdated {len(PROP_MAPPING)} prop file(s) "
        f"and refreshed features.json (read {len(aosp_props)} props)."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
