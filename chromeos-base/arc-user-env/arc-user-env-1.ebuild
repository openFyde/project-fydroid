# Copyright (c) 2017 The Flint OS Authors. All rights reserved.
# Distributed under the terms of the GNU General Public License v2

EAPI="7"

inherit user appid
DESCRIPTION="Create users for arc services"
HOMEPAGE="http://www.fydeos.io"

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="amd64 arm64"

IUSE="
    video_cards_rockchip
    video_cards_v3d
    video_cards_vmware
    video_cards_iris
    video_cards_i965
    video_cards_amdgpu
    arc-vulkan-ui
    android-container-rvc
    android-container-tm
    fydroid-rt_armv8
    "

REQUIRED_USE="
  || ( android-container-rvc android-container-tm )
"

S="${WORKDIR}"

RDEPEND="
    media-fonts/croscorefonts
    "

DEPEND="${RDEPEND}"

get_source_dir() {
  local source_dir=${FILESDIR}
  if use android-container-rvc; then
    source_dir="${source_dir}/rvc"
  else
    source_dir="${source_dir}/tm"
  fi
  if use amd64 ; then
    source_dir="${source_dir}/amd64"
  else
    if use video_cards_rockchip; then
      source_dir="${source_dir}/fydetab"
    elif use video_cards_vmware; then
      source_dir="${source_dir}/arm64_vmware"
    elif use fydroid-rt_armv8; then
      source_dir="${source_dir}/armv8"
    else
      source_dir="${source_dir}/arm64"
    fi
  fi

  echo "$source_dir"
}

src_compile() {
  local source_dir=$(get_source_dir)
  local current_time=$(date "+%s")
  local arc_dir=arc
  einfo "source_dir:${source_dir}"
}

# NOTE: amd64 GPU props are NOT pinned at build time here anymore. A single
# amd64 image ships GL+Vulkan drivers for Intel AND AMD, and VIDEO_CARDS lists
# all of them, so a build-time `use video_cards_amdgpu` check mis-pinned Intel
# (_iris) boards to zink+radeon -> mesa GL zink found no AMD device ->
# eglInitialize failed -> SurfaceFlinger aborted. GPU props for amd64 are now
# selected at RUNTIME by arc-setup (arc-prepare-host-generated-dir detects the
# primary GPU via boot_vga; see project-fydroid arc-setup patch
# 005-arc-runtime-graphics-props). arm64 still pins below (single GPU per
# VIDEO_CARDS, and no x86 PCI VGA node for the runtime detector to read).

# Set a property in build.prop robustly: replace an existing line if present,
# otherwise append. The arm64 build.prop may or may not already carry the line
# depending on the Android image revision it was generated from.
set_build_prop() {
  local prop="$1" key="$2" val="$3"
  if grep -q "^${key}=" "${prop}"; then
    sed -i "s|^${key}=.*|${key}=${val}|" "${prop}" || die "failed to set ${key} in ${prop}"
  else
    echo "${key}=${val}" >> "${prop}" || die "failed to append ${key} to ${prop}"
  fi
}

# Pin the Android Vulkan HAL for arm64. The arm64 fydroid image bundles two ARM
# Vulkan ICDs (vulkan.panfrost.so + vulkan.broadcom.so) and selects one at
# runtime via ro.hardware.vulkan; the Android default is panfrost. GL gallium
# auto-selects by render node, so only Vulkan needs pinning here.
#   default / video_cards_rockchip  -> panfrost  (Mali: RK3588, Realtek RTD1501S)
#   video_cards_v3d                 -> broadcom  (Raspberry Pi V3DV)
#   video_cards_vmware              -> <empty>   (svga: GL only, no HW Vulkan)
configure_vulkan_arm64() {
  local prop="$1"
  local vulkan_hal

  if use video_cards_vmware; then
    vulkan_hal=""
  elif use video_cards_v3d; then
    vulkan_hal="broadcom"
  else
    vulkan_hal="panfrost"
  fi

  einfo "arc-user-env: arm64 vulkan -> ${vulkan_hal:-<none>}"
  set_build_prop "${prop}" "ro.hardware.vulkan" "${vulkan_hal}"
}

src_install() {
    local source_dir=$(get_source_dir)
    local arc_dir=arc
    insinto /etc
    doins -r ${source_dir}/etc/*
    insinto /usr/share
    [ -d ${source_dir}/usr/share ] && doins -r ${source_dir}/usr/share/*

    # amd64 GPU props are selected at runtime by arc-setup (see note above).
    # arm64 bundles both ARM Vulkan ICDs (panfrost + broadcom); pin per board.
    if use arm64; then
        configure_vulkan_arm64 "${ED}/usr/share/arc/properties/build.prop"
    fi

    # Android debugging (adb) off by default. The props are generated from the
    # userdebug Android build, which defaults persist.sys.usb.config=adb, so
    # every fresh /data came up with adbd running. "none" keeps it off until
    # the user enables it; a value already persisted in /data still wins.
    local p
    for p in "${ED}"/usr/share/arc/properties/{build,default}.prop; do
      [[ -f "${p}" ]] && grep -q '^persist.sys.usb.config=' "${p}" || continue
      set_build_prop "${p}" persist.sys.usb.config none
    done
}

pkg_preinst() {
  enewuser cdm-oemcrypto
  enewgroup cdm-oemcrypto
}
