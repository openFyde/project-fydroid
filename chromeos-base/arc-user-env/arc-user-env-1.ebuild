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

# Specialise the installed build.prop to the host GPU. The amd64 fydroid
# image bundles GL+Vulkan drivers for Intel, VMware and AMD; a single image
# is pinned to one card at CrOS build time via VIDEO_CARDS:
#   mesa.loader.driver.override -> Mesa GL (gallium) driver
#   ro.hardware.vulkan          -> Android Vulkan HAL (vulkan.<name>.so)
# AMD GL goes through zink-on-radv (radeonsi is not built); VMware has no
# hardware Vulkan HAL, so its ro.hardware.vulkan is left empty (GL only).
# Intel splits by generation: iris+anv for Gen8+ (Broadwell/Skylake and
# newer), crocus+intel_hasvk for Gen4-7 (Sandy/Ivy Bridge, Bay Trail,
# Haswell). i965 is checked before iris, so a board enabling both Intel
# generations resolves to the old-Intel drivers.
configure_video_card() {
  local prop="$1"
  local gl_driver vulkan_hal

  if use video_cards_amdgpu; then
    gl_driver="zink"
    vulkan_hal="radeon"
    echo "mesa.loader.driver.override=zink" >> ${prop}
    echo "mesa.libgl.kopper.disable=1" >> ${prop}
  elif use video_cards_vmware; then
    gl_driver="svga"
    vulkan_hal=""
  elif use video_cards_i965; then
    # Old Intel (Gen4-7). Checked before iris so i965+iris -> old-Intel.
    gl_driver="crocus"
    vulkan_hal="intel_hasvk"
  else
    # default / video_cards_iris (Gen8+)
    gl_driver="iris"
    vulkan_hal="intel"
  fi

  einfo "arc-user-env: video card -> GL=${gl_driver} vulkan=${vulkan_hal:-<none>}"
  sed -i \
    -e "s|^ro\.hardware\.vulkan=.*|ro.hardware.vulkan=${vulkan_hal}|" \
    "${prop}" || die "failed to set video card props in ${prop}"
}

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

    # The amd64 image ships drivers for all three cards; pin build.prop to
    # the one selected via VIDEO_CARDS. The arm64 image bundles both ARM Vulkan
    # ICDs (panfrost + broadcom), so pin ro.hardware.vulkan per board there too.
    if use amd64; then
        configure_video_card "${ED}/usr/share/arc/properties/build.prop"
    elif use arm64; then
        configure_vulkan_arm64 "${ED}/usr/share/arc/properties/build.prop"
    fi
}

pkg_preinst() {
  enewuser cdm-oemcrypto
  enewgroup cdm-oemcrypto
}
