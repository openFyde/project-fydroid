# Copyright (c) 2018 The Fyde OS Authors. All rights reserved.
# Distributed under the terms of the BSD

EAPI="7"

inherit user


DESCRIPTION="empty project"
HOMEPAGE="http://fydeos.com"

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="arm64 amd64"
# houdini / ndk_translation: which ARM-on-x86 translator this (amd64) board ships.
# Set per board profile (houdini=Intel, ndk_translation=AMD); mutually exclusive.
IUSE="video_cards_rockchip video_cards_vmware houdini ndk_translation"

REQUIRED_USE="
  arm64? (
    || ( video_cards_rockchip video_cards_vmware )
  )
"


RDEPEND="chromeos-base/arc-user-env"

DEPEND="${RDEPEND}"

FTP_GITLAB_BASE_URI="ftp://ftp:ftp@ftp.fydeos.xyz/gitlab/"
RESTRICT+=" mirror network-sandbox"

FYDEBASE_URI="ftp://ftp:ftp@ftp.fydeos.xyz/${PN}"
APPLEVM_URI="${FYDEBASE_URI}/${PN}-applevm-${PV}.tar.gz"
RK3588_URI="${FYDEBASE_URI}/${PN}-rk3588-${PV}.tar.gz"
AMD64_URI="${FYDEBASE_URI}/${PN}-amd64-${PV}.tar.gz"

SRC_URI="
  arm64? (
    video_cards_vmware? ( ${APPLEVM_URI} )
    video_cards_rockchip? ( ${RK3588_URI} )
  )
  amd64? ( ${AMD64_URI} )
"
S="${WORKDIR}"

pkg_setup() {
  enewgroup android-root
  enewuser android-root
}

src_install() {
  local image_src=${S}

  # SELinux policy + arc_file_contexts differ per board; files/ holds one
  # subdir per board (see files/update_fydroid_selinux_context.sh). Pick the board
  # from ARCH + video_cards USE flags.
  local board
  if use amd64; then
    board="amd64"
  elif use arm64 && use video_cards_rockchip; then
    board="arm64"
  elif use arm64 && use video_cards_vmware; then
    board="apple"
  else
    die "android-container-rvc: cannot determine board from ARCH/video_cards USE flags"
  fi

  insinto /etc/selinux/intermediates
  doins ${FILESDIR}/${board}/*.cil ${FILESDIR}/${board}/arc_file_contexts
  insinto /opt/google/containers/android
  doins system.raw.img vendor.raw.img

  # Dual native bridge (amd64 only): install the board's ARM-on-x86 translator
  # squashfs as native_bridge.squashfs. arc-base's config.json loop-mounts it at
  # the container's /vendor/nb and arc-setup's pre-chroot hook binds its guest ARM
  # ISA dirs. Selection is by USE flag (houdini=Intel, ndk_translation=AMD; houdini
  # SIGTRAPs on AMD). Both images are produced by the fydroid Android build
  # (m nativebridgeimages) and shipped in the amd64 tarball. arm64/apple boards
  # run ARM natively and ship neither. See
  # device/fydeos/docs/native-bridge-dual-squashfs.md.
  if use amd64; then
    if use ndk_translation; then
      newins ndk_translation.squashfs native_bridge.squashfs
    elif use houdini; then
      newins houdini.squashfs native_bridge.squashfs
    fi
  fi

  keepdir /opt/google/containers/android/rootfs/root
  keepdir /opt/google/containers/android/rootfs/android-data
  fowners android-root:android-root /opt/google/containers/android/rootfs
  fowners android-root:android-root /opt/google/containers/android/rootfs/root
  fowners android-root:android-root /opt/google/containers/android/rootfs/android-data
  fperms 755 /opt/google/containers/android/rootfs/root
  fperms 500 /opt/google/containers/android/rootfs/android-data
  fperms 500 /opt/google/containers/android/rootfs
}
