#!/usr/bin/env bash
# Refresh the SELinux cil files and arc_file_contexts from an AOSP build's
# output into a PER-BOARD subdirectory of files/, so artefacts for several
# boards can coexist (the policy and file_contexts differ per board). Run after
# rebuilding `m systemrawimage vendorrawimage` for the board, to stage updated
# artefacts for the chromeos-base/android-container-rvc package.
#
# The ebuild installs the matching board's files/<board>/ at build time
# (selected from ARCH + video_cards USE flags), so keep the <board> names in
# sync with the ebuild:
#     fydroid-rt_amd64  -> amd64   (CrOS amd64)
#     fydroid-rt_arm64  -> arm64   (CrOS arm64, video_cards_rockchip)
#     fydroid-rt_apple  -> apple   (CrOS arm64, video_cards_vmware)
#
# Usage:
#   update_fydroid_selinux_context.sh <aosp-root> [product] [board]
#
# - product: AOSP lunch product under out/target/product/. Auto-detected if
#            only one product is built.
# - board:   output subdir under files/. Defaults to <product> with the
#            "fydroid-rt_" prefix stripped (fydroid-rt_amd64 -> amd64).
#
# Examples:
#   update_fydroid_selinux_context.sh ~/aosp11 fydroid-rt_amd64          # -> files/amd64/
#   update_fydroid_selinux_context.sh ~/aosp11 fydroid-rt_arm64          # -> files/arm64/
#   update_fydroid_selinux_context.sh ~/aosp11 fydroid-rt_apple apple    # explicit board

set -euo pipefail

usage() {
    sed -n '/^# Usage:/,/^$/p' "$0" | sed 's/^# \?//'
    exit "${1:-2}"
}

[[ $# -ge 1 && $# -le 3 ]] || usage
[[ "${1:-}" == "-h" || "${1:-}" == "--help" ]] && usage 0

AOSP_ROOT="$(realpath "$1")"
[[ -d "$AOSP_ROOT" ]] || { echo "error: $AOSP_ROOT is not a directory" >&2; exit 1; }

PRODUCT_ROOT="$AOSP_ROOT/out/target/product"
[[ -d "$PRODUCT_ROOT" ]] || {
    echo "error: $PRODUCT_ROOT not found — has AOSP been built?" >&2
    exit 1
}

# Resolve product dir: explicit arg, else the only subdir, else fail.
if [[ $# -ge 2 ]]; then
    PRODUCT="$2"
else
    mapfile -t found < <(find "$PRODUCT_ROOT" -mindepth 1 -maxdepth 1 -type d -printf '%f\n')
    if [[ ${#found[@]} -eq 0 ]]; then
        echo "error: no product dirs under $PRODUCT_ROOT" >&2; exit 1
    elif [[ ${#found[@]} -gt 1 ]]; then
        echo "error: multiple products found (${found[*]}); pass one as the second arg" >&2
        exit 1
    fi
    PRODUCT="${found[0]}"
fi

# Board = output subdir. Explicit 3rd arg, else product minus "fydroid-rt_".
BOARD="${3:-${PRODUCT#fydroid-rt_}}"
[[ -n "$BOARD" ]] || { echo "error: could not derive board from product '$PRODUCT'" >&2; exit 1; }

OUT="$PRODUCT_ROOT/$PRODUCT"
[[ -d "$OUT" ]] || { echo "error: $OUT not found" >&2; exit 1; }

# The plat<->vendor compat mapping must match the vendor sepolicy version
# (BOARD_SEPOLICY_VERS), which the build records in plat_sepolicy_vers.txt. The
# vendor cil references versioned attrs (sepolicy_file_<VERS>_0 etc.) that only
# mapping/<VERS>.cil defines, so picking the wrong file leaves them undefined.
# AOSP 11 (rvc) -> 30.0, AOSP 13 (tm) -> 33.0. Read it instead of hardcoding.
SEPOLICY_VERS="$(tr -d '[:space:]' < "$OUT/vendor/etc/selinux/plat_sepolicy_vers.txt")"
[[ -n "$SEPOLICY_VERS" ]] || { echo "error: empty plat_sepolicy_vers.txt in $OUT" >&2; exit 1; }

# Per-board destination under files/ (this script's directory).
FILES_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
DST="$FILES_DIR/$BOARD"

declare -A SRC=(
    [plat_sepolicy.cil]="$OUT/system/etc/selinux/plat_sepolicy.cil"
    [mapping.cil]="$OUT/system/etc/selinux/mapping/${SEPOLICY_VERS}.cil"
    [plat_pub_versioned.cil]="$OUT/vendor/etc/selinux/plat_pub_versioned.cil"
    [vendor_sepolicy.cil]="$OUT/vendor/etc/selinux/vendor_sepolicy.cil"
)

# Verify everything exists up front so we don't half-update on failure.
missing=0
for name in "${!SRC[@]}"; do
    if [[ ! -f "${SRC[$name]}" ]]; then
        echo "error: missing source: ${SRC[$name]}" >&2
        missing=1
    fi
done
PLAT_FC="$OUT/system/etc/selinux/plat_file_contexts"
VENDOR_FC="$OUT/vendor/etc/selinux/vendor_file_contexts"
for f in "$PLAT_FC" "$VENDOR_FC"; do
    [[ -f "$f" ]] || { echo "error: missing source: $f" >&2; missing=1; }
done
(( missing == 0 )) || exit 1

mkdir -p "$DST"

echo "Source:  $OUT"
echo "Product: $PRODUCT"
echo "Board:   $BOARD"
echo "Sepolicy version: $SEPOLICY_VERS  (mapping/${SEPOLICY_VERS}.cil)"
echo "Target:  $DST"
echo

for name in plat_sepolicy.cil mapping.cil plat_pub_versioned.cil vendor_sepolicy.cil; do
    cp -- "${SRC[$name]}" "$DST/$name"
    printf '  %-25s  %8d bytes\n' "$name" "$(stat -c '%s' "$DST/$name")"
done

# Paths that CrOS host policy also defines. Concatenating the AOSP entries
# blind produces:
#   - "Multiple same specifications" warnings (same label, both sides) which
#     this version of setfiles refuses to parse, and
#   - "Multiple different specifications" errors for /dev/iio:device and
#     /dev/urandom where CrOS uses cros_iio_device / urandom_device but AOSP
#     uses iio_device / random_device.
# Strip the AOSP entries for these paths so the CrOS side wins; the host
# devices are owned by CrOS at runtime anyway.
CROS_OWNED_PATHS_RE='^(/sys|/dev/(console|input\(/\.\*\)\?|iio:device\[0-9\]\+|kmsg|null|ptmx|pts\(/\.\*\)\?|random|snd\(/\.\*\)\?|urandom|zero))[[:space:]]'

# arc-setup's prechroot hook (RestoreContextOnPreChroot) restorecon's the
# container's dev, oem/etc, var/run/{arc/*,chrome,cras}, sys/kernel/debug and
# the build.prop/default.prop files through the HOST path
# /opt/google/containers/android/rootfs/root/<path>, trusting that "Chrome OS'
# file_contexts does recognize paths with the |rootfs| prefix". Google's ARC++
# container policy shipped those prefixed entries; without them every such
# path falls through to CrOS's /opt(/.*)? rule and becomes cros_system_file,
# so /dev/binder, /dev/hwbinder, /dev/__properties__, ... are mislabelled and,
# with SELinux enforcing, arc-setup aborts (devpts/device associate) and every
# Android domain is denied its binder. Emit prefixed copies of those entries,
# taken from the UNFILTERED plat+vendor file_contexts: the CrOS-owned filter
# above exists only because the unprefixed /dev/null etc. collide with host
# paths, and inside the container we want Android's labels for them.
ARC_ROOTFS_PREFIX=/opt/google/containers/android/rootfs/root
PREFIXED_PATHS_RE='^/(dev|oem|var/run|sys/kernel/debug|default\\\.prop|system/build\\\.prop|vendor/build\\\.prop)([/(?[:space:]]|$)'

{
    cat -- "$PLAT_FC" "$VENDOR_FC" | grep -vE "$CROS_OWNED_PATHS_RE"
    echo
    echo "# Container paths as arc-setup's prechroot hook sees them (see"
    echo "# update_fydroid_selinux_context.sh)."
    cat -- "$PLAT_FC" "$VENDOR_FC" \
        | grep -E "$PREFIXED_PATHS_RE" \
        | sed -E "s|^/|${ARC_ROOTFS_PREFIX}/|"
} > "$DST/arc_file_contexts"
printf '  %-25s  %8d bytes  (= plat + vendor file_contexts, CrOS-owned filtered)\n' \
    "arc_file_contexts" "$(stat -c '%s' "$DST/arc_file_contexts")"

echo
echo "Done."
