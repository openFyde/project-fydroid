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
    update_props.py <aosp_dir> --all

Examples:
    update_props.py ~/aosp11 fydroid-rt_arm64 arm64   # -> rvc/arm64/
    update_props.py ~/aosp13 fydroid-rt_arm64 arm64   # -> tm/arm64/
    update_props.py ~/aosp13 --all                    # -> every tm/ board
    update_props.py ~/aosp13 --all --signed           # props of the release build

--all refreshes every CrOS board of the build's codename from its AOSP product,
as listed in BOARDS_BY_CODENAME (several CrOS boards can share one product).

--signed reads the props from out/target/product/<source_board>/signed/, the
re-signed trees that device/fydeos/fydroid-rt-common/scripts/sign_raw_images.sh
packs the release images from. Use it whenever the images being published came
from that script: only the signed props carry the "release-keys" build tag.

The source board is the AOSP product name (the directory under
out/target/product/). The target board is the CrOS board name (arm64,
amd64, fydetab, ...).

Output goes to <codename>/<target_board>/usr/share/arc/properties/ — the
AOSP release codename (rvc for 11, tm for 13, ...) is auto-detected from the
build's ro.build.version.sdk (CODENAME_BY_SDK), so each AOSP version's prop set
lives in its own folder instead of overwriting a single shared board folder.

The known prop layout (CrOS file -> candidate AOSP source paths) is hardcoded in
PROP_MAPPING; paths that moved across AOSP versions list the newest first with
older ones as fallbacks. Files AOSP no longer emits (e.g. default.prop on 12+)
are synthesized from SYNTHESIZED. Extend either if a new *.prop is added.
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

# Map of <CrOS file under usr/share/arc/properties/> -> ordered list of
# candidate source paths under out/target/product/<board>/. The first that
# exists wins. Several paths changed between AOSP 11 and 13 — notably AOSP 12+
# moved each partition's build.prop to <partition>/etc/build.prop — so the
# AOSP-13 path is listed first with the AOSP-11 path kept as a fallback.
PROP_MAPPING = {
    "default.prop":          ["root/default.prop"],
    "build.prop":            ["system/build.prop"],
    "vendor_build.prop":     ["vendor/build.prop"],
    "product_build.prop":    ["system/product/etc/build.prop",
                              "system/product/build.prop"],
    "system_ext_build.prop": ["system/system_ext/etc/build.prop",
                              "system/system_ext/build.prop"],
    "odm_build.prop":        ["vendor/odm/etc/build.prop",
                              "vendor/odm/build.prop"],
    # DLKM (dynamic loadable kernel module) partitions. New in AOSP 12+/13; absent
    # on AOSP 11 (rvc), so these are listed in OPTIONAL below and skipped — not
    # failed — when the source build doesn't emit them. Source paths mirror the
    # image's partition nesting (system_dlkm under system/, *_dlkm under vendor/).
    "system_dlkm_build.prop": ["system/system_dlkm/etc/build.prop"],
    "vendor_dlkm_build.prop": ["vendor/vendor_dlkm/etc/build.prop"],
    "odm_dlkm_build.prop":    ["vendor/odm_dlkm/etc/build.prop"],
}

# Props silently skipped (not treated as a missing-file failure) when no
# PROP_MAPPING candidate exists. Used for partitions only some AOSP versions
# emit — the *_dlkm partitions exist on AOSP 13 (tm) but not AOSP 11 (rvc).
OPTIONAL = {
    "system_dlkm_build.prop",
    "vendor_dlkm_build.prop",
    "odm_dlkm_build.prop",
}

# CrOS files to synthesize when none of their PROP_MAPPING candidates exist.
# AOSP 12+ no longer emits a standalone root/default.prop: the legacy default
# properties are folded into the per-partition build.prop files, and
# PRODUCT_DEFAULT_PROPERTY_OVERRIDES (the fydroid ro.boot.container=1) is
# dropped from the staging tree entirely. arc-setup still bind-mounts a host
# default.prop into the container though, and ro.boot.container=1 — which gates
# Build.IS_CONTAINER and many ARC framework code paths — must be present. So
# synthesize default.prop when there is no source file for it (AOSP 13).
SYNTHESIZED = {
    "default.prop": "ro.boot.container=1\n",
}

# AOSP platform SDK -> release codename. The refreshed props are written under
# <codename>/<board>/ so each AOSP version's set lives side by side (aosp11 -> rvc,
# aosp13 -> tm) instead of overwriting a single shared board folder.
CODENAME_BY_SDK = {
    "30": "rvc",   # Android 11
    "31": "sc",    # Android 12
    "32": "sc-v2",  # Android 12L
    "33": "tm",    # Android 13
    "34": "udc",   # Android 14
}

# CrOS board -> AOSP product, per codename, for --all. A CrOS board that runs
# another board's Android build (fydetab = the arm64 build) maps to that product.
BOARDS_BY_CODENAME = {
    "tm": {
        "amd64":        "fydroid-rt_amd64",
        "arm64":        "fydroid-rt_arm64",
        "arm64_vmware": "fydroid-rt_apple",
        "armv8":        "fydroid-rt_armv8",
        "fydetab":      "fydroid-rt_arm64",
    },
}

# Max length for a build fingerprint. Android's PROP_VALUE_MAX is 92, so a value
# read via the legacy __system_property_get()/__system_property_read() must be
# <= 91 chars. Some apps (e.g. WeChat) still use those and abort/misbehave on a
# longer ro.build.fingerprint. The fingerprint style is fixed at build time
# (BUILD_FINGERPRINT_{BRAND,PRODUCT,DEVICE} -> fyde/fydroid_rt/<device>); this is
# only a guard that flags a regression, it does not rewrite anything.
MAX_FINGERPRINT_LEN = 91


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
        nargs="?",
        help="AOSP product name (directory under out/target/product/).",
    )
    parser.add_argument(
        "target_board",
        nargs="?",
        help="CrOS board directory beside this script (e.g. arm64).",
    )
    parser.add_argument(
        "--all",
        action="store_true",
        help="Refresh every board in BOARDS_BY_CODENAME for the build's "
             "codename instead of a single source/target pair.",
    )
    parser.add_argument(
        "--signed",
        action="store_true",
        help="Read props from <product>/signed/ (output of sign_raw_images.sh) "
             "instead of the build's staging tree.",
    )
    args = parser.parse_args()
    if args.all == bool(args.source_board or args.target_board):
        parser.error("give either <source_board> <target_board> or --all")
    if not args.all and not args.target_board:
        parser.error("<target_board> is required")
    return args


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
    """Rewrite `<key>.fingerprint=fyde/...` to `<key>.fingerprint=google/...`.

    OpenGApps' installer checks the brand portion of ro.build.fingerprint
    (the slash-separated prefix). The build emits BUILD_FINGERPRINT_BRAND `fyde`,
    which OpenGApps rejects. Replace only the brand prefix; the rest of
    the fingerprint (product/device/version/build-id/build-tags) is left
    intact so it still uniquely identifies this build.

    Returns the number of lines rewritten.
    """
    text = prop_path.read_text(encoding="utf-8")
    count = text.count("fingerprint=fyde/")
    if count == 0:
        return 0
    prop_path.write_text(
        text.replace("fingerprint=fyde/", "fingerprint=google/"),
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

    # Every *.prop: rewrite fingerprint brand `fyde` -> `google` for OpenGApps.
    rewritten = normalize_fingerprint_brand(dst)
    if rewritten:
        suffix += f"  [fingerprint brand x{rewritten}]"

    print(f"  OK    {dst.name:<24}  <-  {src.relative_to(src_root)}{suffix}")


def enforce_fingerprint_length(fingerprint: str) -> str:
    """Shorten a build fingerprint to MAX_FINGERPRINT_LEN chars, warning if so.

    Apps that read ro.build.fingerprint via the legacy
    __system_property_get()/__system_property_read() (e.g. WeChat) only get the
    first 91 chars (PROP_VALUE_MAX-1) and abort/misbehave on a longer value. The
    build normally emits ~88 chars (BUILD_FINGERPRINT_{BRAND,PRODUCT,DEVICE} ->
    fyde/fydroid_rt/<device>), but if a rename ever pushes it over, cut it back
    here so the deployed prop set is always safe.

    A fingerprint is BRAND/PRODUCT/DEVICE:VERSION/BUILD_ID/BUILD_NUMBER:VARIANT/TAGS.
    The BUILD_NUMBER (e.g. simon07021919) is the only free-form, disposable
    component, so trim its tail first — that keeps every structural field intact.
    If trimming the whole build number still isn't enough (or the string isn't
    shaped like a fingerprint), fall back to a hard truncation. Always warns when
    it changes anything. Returns the (possibly shortened) fingerprint.
    """
    n = len(fingerprint)
    if n <= MAX_FINGERPRINT_LEN:
        return fingerprint

    over = n - MAX_FINGERPRINT_LEN
    shortened = None
    parts = fingerprint.split(":")
    # parts[1] == VERSION/BUILD_ID/BUILD_NUMBER; trim the BUILD_NUMBER tail.
    if len(parts) >= 2 and "/" in parts[1]:
        head, sep, build_number = parts[1].rpartition("/")
        if len(build_number) >= over:
            parts[1] = head + sep + build_number[: len(build_number) - over]
            shortened = ":".join(parts)
    if shortened is None:
        # Build number can't absorb it (or unexpected shape) — hard cut.
        shortened = fingerprint[:MAX_FINGERPRINT_LEN]

    print(f"  WARN  fingerprint was {n} chars (> {MAX_FINGERPRINT_LEN}); legacy "
          f"__system_property_get() truncates it and apps like WeChat break.\n"
          f"        Shortened to {len(shortened)} chars (fix it at build time via "
          f"BUILD_FINGERPRINT_{{BRAND,PRODUCT,DEVICE}}):\n"
          f"          {fingerprint}\n"
          f"          -> {shortened}", file=sys.stderr)
    return shortened


def sync_fingerprints(target_dir: Path) -> int:
    """Force every *.fingerprint in the board's prop files to one value.

    arc-setup expects a single coherent build fingerprint across all partitions
    (ro.{system,vendor,product,system_ext,odm,bootimage}.build.fingerprint and
    the bare ro.build.fingerprint). The authority is ro.build.fingerprint in
    default.prop — the host-bind-mounted prop. default.prop is synthesized on
    AOSP 12+ without one, so seed it from build.prop's ro.build.fingerprint (or
    ro.system.build.fingerprint). Then any *.fingerprint that differs — in any
    deployed *.prop — is rewritten to match. Returns the number rewritten.
    """
    default_prop = target_dir / "default.prop"
    build_prop = target_dir / "build.prop"

    def fp(path: Path, key: str) -> str | None:
        return parse_prop_file(path).get(key) if path.is_file() else None

    canonical = (fp(default_prop, "ro.build.fingerprint")
                 or fp(build_prop, "ro.build.fingerprint")
                 or fp(build_prop, "ro.system.build.fingerprint"))
    if not canonical:
        print("  WARN  no fingerprint found to sync from", file=sys.stderr)
        return 0

    # Enforce the 91-char cap: if the canonical fingerprint is too long, shorten
    # it (with a warning) before it's unified across every partition below.
    canonical = enforce_fingerprint_length(canonical)

    # default.prop is the authority — make sure it actually carries it.
    if fp(default_prop, "ro.build.fingerprint") is None and default_prop.is_file():
        text = default_prop.read_text(encoding="utf-8")
        if text and not text.endswith("\n"):
            text += "\n"
        default_prop.write_text(
            text + f"ro.build.fingerprint={canonical}\n", encoding="utf-8"
        )
        print(f"  SEED  default.prop              ro.build.fingerprint")

    total = 0
    for prop in sorted(target_dir.glob("*.prop")):
        lines = prop.read_text(encoding="utf-8").splitlines()
        changed = 0
        for i, line in enumerate(lines):
            key, sep, value = line.partition("=")
            if not sep or key.strip().startswith("#"):
                continue
            if key.strip().endswith(".fingerprint") and value.strip() != canonical:
                lines[i] = f"{key.strip()}={canonical}"
                changed += 1
        if changed:
            prop.write_text("\n".join(lines) + "\n", encoding="utf-8")
            total += changed
            print(f"  SYNC  {prop.name:<24}  {changed} fingerprint(s) "
                  f"-> default.prop")
    if total:
        print(f"  OK    fingerprints unified ({total} rewritten) to:\n"
              f"          {canonical}")
    else:
        print(f"  OK    fingerprints already consistent:\n          {canonical}")
    return total


def detect_codename(aosp_product_dir: Path) -> str:
    """Return the AOSP release codename (rvc/tm/...) for this build.

    Derived from ro.build.version.sdk in system/build.prop. Falls back to
    ``sdk<NN>`` if the SDK isn't in CODENAME_BY_SDK so output still lands in a
    version-specific folder rather than silently overwriting another release's.
    """
    sdk = parse_prop_file(aosp_product_dir / "system" / "build.prop").get(
        "ro.build.version.sdk", ""
    )
    return CODENAME_BY_SDK.get(sdk, f"sdk{sdk}" if sdk else "unknown")


def update_board(aosp_dir: Path, source_board: str, target_board: str,
                 codename: str | None = None, signed: bool = False) -> int:
    """Refresh one CrOS board's props from one AOSP product. Returns an exit
    code. If codename is given, the build must match it (--all uses this so a
    stale product of another AOSP version is refused rather than misfiled)."""
    aosp_product_dir = aosp_dir / "out" / "target" / "product" / source_board
    if signed:
        aosp_product_dir /= "signed"
    if not aosp_product_dir.is_dir():
        hint = (f"run sign_raw_images.sh for {source_board} first" if signed
                else f"did you build {source_board} yet?")
        print(
            f"error: AOSP product dir not found: {aosp_product_dir}\n"
            f"       ({hint})",
            file=sys.stderr,
        )
        return 2

    detected = detect_codename(aosp_product_dir)
    if codename is not None and detected != codename:
        print(f"error: {source_board} is a {detected} build, expected {codename}",
              file=sys.stderr)
        return 2
    codename = detected

    script_dir = Path(__file__).resolve().parent
    target_board_root = script_dir / codename / target_board
    target_dir = target_board_root / "usr" / "share" / "arc" / "properties"
    new_board = not target_dir.is_dir()
    target_dir.mkdir(parents=True, exist_ok=True)

    print(f"AOSP   : {aosp_product_dir}")
    print(f"codename: {codename}")
    print(f"target : {target_dir}{'  (created)' if new_board else ''}")
    print()

    failed = []
    aosp_props: dict[str, str] = {}
    for cros_name, candidates in PROP_MAPPING.items():
        dst = target_dir / cros_name
        src = next(
            (aosp_product_dir / rel for rel in candidates
             if (aosp_product_dir / rel).is_file()),
            None,
        )
        if src is not None:
            copy_one(src, dst, aosp_product_dir)
        elif cros_name in SYNTHESIZED:
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(SYNTHESIZED[cros_name], encoding="utf-8")
            normalize_fingerprint_brand(dst)
            n = len(SYNTHESIZED[cros_name].split())
            print(f"  SYNTH {cros_name:<24}  (no source in AOSP out; "
                  f"wrote {n} prop(s))")
        elif cros_name in OPTIONAL:
            # Partition this AOSP version doesn't emit (e.g. *_dlkm on AOSP 11).
            # Drop any stale copy so the deployed set matches this build.
            if dst.is_file():
                dst.unlink()
            print(f"  SKIP  {cros_name:<24}  (optional; not in this AOSP build)")
            continue
        else:
            print(f"  MISS  {cros_name}  (no candidate: "
                  f"{', '.join(candidates)})", file=sys.stderr)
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
    sync_fingerprints(target_dir)
    # Re-read deployed props (post fingerprint sync) so features.json reflects
    # the final, unified values.
    aosp_props = {}
    for cros_name in PROP_MAPPING:
        aosp_props.update(parse_prop_file(target_dir / cros_name))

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


def main() -> int:
    args = parse_args()

    aosp_dir = args.aosp_dir.expanduser().resolve()
    if not aosp_dir.is_dir():
        print(f"error: AOSP dir not found: {aosp_dir}", file=sys.stderr)
        return 2

    if not args.all:
        return update_board(aosp_dir, args.source_board, args.target_board,
                            signed=args.signed)

    # The codename comes from the build itself; any board's product will do.
    products = aosp_dir / "out" / "target" / "product"
    codename = next(
        (detect_codename(products / src)
         for boards in BOARDS_BY_CODENAME.values() for src in boards.values()
         if (products / src / "system" / "build.prop").is_file()),
        None,
    )
    boards = BOARDS_BY_CODENAME.get(codename or "")
    if not boards:
        print(f"error: no --all board list for codename {codename!r} "
              f"(see BOARDS_BY_CODENAME)", file=sys.stderr)
        return 2

    failed = []
    for target_board, source_board in boards.items():
        print(f"=== {codename}/{target_board}  <-  {source_board}")
        if update_board(aosp_dir, source_board, target_board, codename,
                        args.signed) != 0:
            failed.append(target_board)
        print()

    if failed:
        print(f"FAILED: {', '.join(failed)}", file=sys.stderr)
        return 1
    print(f"All {len(boards)} {codename} board(s) updated: {', '.join(boards)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
