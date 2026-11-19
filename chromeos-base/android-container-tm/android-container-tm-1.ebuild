# Copyright (c) 2018 The Fyde OS Authors. All rights reserved.
# Distributed under the terms of the BSD

EAPI="7"

inherit user


DESCRIPTION="empty project"
HOMEPAGE="http://fydeos.com"

LICENSE="BSD-Google"
# Subslot = the revision, so selinux-policy (DEPENDs on :0=) rebuilds its
# policy from this package's cils whenever it is revbumped.
SLOT="0/${PVR}"
KEYWORDS="arm64 amd64"
# houdini / ndk_translation: which ARM-on-x86 translator this (amd64) board ships.
# Set per board profile (houdini=Intel, ndk_translation=AMD); mutually exclusive.
# Ignored on amd64 video_cards_vmware, which ships both and chooses at boot from
# the host CPU -- see the dual native bridge block in src_install().

IUSE="video_cards_rockchip video_cards_vmware houdini ndk_translation fydroid-rt_armv8 repack-xz"

RDEPEND="chromeos-base/arc-user-env"

DEPEND="${RDEPEND}"

# mksquashfs/unsquashfs run on the build host to recompress the container images.
BDEPEND="app-arch/squashfs-tools"

FTP_GITLAB_BASE_URI="ftp://ftp:ftp@ftp.fydeos.xyz/gitlab/"
RESTRICT+=" mirror network-sandbox"

FYDEBASE_URI="https://github.com/openFyde/fyDroid/releases/download/${PV}"
APPLEVM_URI="${FYDEBASE_URI}/${PN}-applevm-${PV}.tar.gz"
RK3588_URI="${FYDEBASE_URI}/${PN}-rk3588-${PV}.tar.gz"
AMD64_URI="${FYDEBASE_URI}/${PN}-amd64-${PV}.tar.gz"
ARMV8_URI="${FYDEBASE_URI}/${PN}-armv8-${PV}.tar.gz"

SRC_URI="
  arm64? (
    video_cards_vmware? ( ${APPLEVM_URI} )
    !video_cards_vmware? (
      fydroid-rt_armv8?  ( ${ARMV8_URI}  )
      !fydroid-rt_armv8? ( ${RK3588_URI} )
    )
  )
  amd64? ( ${AMD64_URI} )
"
S="${WORKDIR}"

pkg_setup() {
  enewgroup android-root
  enewuser android-root
}

# Recompress a squashfs container image in place from its shipped zstd to xz at
# the maximum ratio squashfs supports, to reclaim rootfs space on the tight amd64
# board. The images carry SELinux (security.*) labels; a plain non-root
# unsquashfs would silently drop them, so we read the tree through a kernel
# read-only loop mount (which faithfully exposes every xattr namespace) and run
# mksquashfs as root so those labels, ownership and any device nodes survive.
#   -b 1M       : 1 MiB blocks, the largest squashfs allows -> best ratio
#   -Xbcj x86   : x86 BCJ filter only. The board kernel enables CONFIG_XZ_DEC_X86
#                 but NOT CONFIG_XZ_DEC_ARM / _ARMTHUMB, so those filters would
#                 produce blocks it cannot decode ("xz decompression failed, data
#                 probably corrupt"). mksquashfs tries x86 and no-filter per block
#                 and keeps the best, so every block stays decodable.
#   -xattrs     : keep security.selinux et al.
fydroid_repack_xz() {
  local in="$1"
  local out="${in}.xz-repack"
  local mnt="${T}/repack.$$"

  # Skip images the AOSP build already shipped as xz. The repack is a mount +
  # full re-squash of a ~470 MB image and is pure cost when the compression is
  # already what we want; it is also not idempotent in any useful sense, since
  # re-squashing an xz image just reproduces it. unsquashfs -s reads the
  # superblock only, so this is a cheap check.
  local comp
  comp=$(unsquashfs -s "${in}" 2>/dev/null | awk '/^Compression/ {print $2}')
  if [[ "${comp}" == "xz" ]]; then
    einfo "skipping ${in}: already xz ($(du -h "${in}" | cut -f1))"
    return 0
  fi
  einfo "repacking ${in} from ${comp:-unknown} to xz"

  mkdir -p "${mnt}" || die "repack: mkdir ${mnt}"
  sudo mount -t squashfs -o loop,ro "${in}" "${mnt}" \
    || die "repack: mount ${in} failed"
  sudo mksquashfs "${mnt}" "${out}" -noappend -no-recovery \
      -comp xz -b 1M -Xbcj x86 -xattrs \
    || { sudo umount "${mnt}"; die "repack: mksquashfs ${in} failed"; }
  sudo umount "${mnt}" || die "repack: umount ${mnt}"
  rmdir "${mnt}"

  # mksquashfs wrote the output as root; hand it back so doins/newins can read it.
  sudo chown "$(id -u):$(id -g)" "${out}" || die "repack: chown ${out}"
  mv -f "${out}" "${in}" || die "repack: replace ${in}"
  einfo "repacked ${in} to xz ($(du -h "${in}" | cut -f1))"
}

src_compile() {
  # amd64 rootfs is space-constrained (new GPU drivers/firmware); recompress the
  # container squashfs images from their shipped zstd to xz to reclaim space.
  # Both ARM-on-x86 translator images are repacked -- a physical board installs
  # only the USE-selected one, vmware ships both -- so every selection is xz.
  # arm64/apple boards ship separately and are left untouched.
  use repack-xz || return 0

  fydroid_repack_xz system.raw.img
  fydroid_repack_xz vendor.raw.img
  [[ -f ndk_translation.squashfs ]] && fydroid_repack_xz ndk_translation.squashfs
  [[ -f houdini.squashfs ]] && fydroid_repack_xz houdini.squashfs
}

src_install() {
  local image_src=${S}

  # SELinux policy + arc_file_contexts differ per board; files/ holds one
  # subdir per board (see files/update_fydroid_selinux_context.sh). Pick the board
  # from ARCH + video_cards USE flags.
  local board
  if use amd64; then
    board="amd64"
  elif use arm64 && use video_cards_vmware; then
    board="apple"
  elif use arm64 && use fydroid-rt_armv8; then
    # armv8 boards (rpi4, xpressreal) take the armv8 image from SRC_URI, so
    # they need the policy generated from the same tree.
    board="armv8"
  elif use arm64; then
    board="arm64"
  else
    die "android-container-rvc: cannot determine board from ARCH/video_cards USE flags"
  fi

  insinto /etc/selinux/intermediates
  doins ${FILESDIR}/${board}/*.cil ${FILESDIR}/${board}/arc_file_contexts
  insinto /opt/google/containers/android
  doins system.raw.img vendor.raw.img

  # Dual native bridge (amd64 only): install the board's ARM-on-x86 translator
  # squashfs. mount_arc_root.sh loop-mounts it at
  # /opt/google/containers/android/nb, arc-base's config.json binds that into the
  # container at /vendor/nb, and arc-setup's pre-chroot hook binds its guest ARM
  # ISA dirs. Both images are produced by the fydroid Android build
  # (m nativebridgeimages) and shipped in the amd64 tarball. arm64/apple boards
  # run ARM natively and ship neither. See
  # device/fydeos/docs/native-bridge-dual-squashfs.md.
  #
  # houdini and ndk_translation are mutually exclusive USE flags (houdini=Intel,
  # ndk_translation=AMD; houdini SIGTRAPs on AMD), so a physical board picks one
  # here and installs it under the single name native_bridge.squashfs.
  #
  # VMware is the exception: one image runs on whatever CPU the host happens to
  # have, so the choice cannot be made at build time. Install BOTH images under
  # their own names and no native_bridge.squashfs at all -- mount_arc_root.sh
  # picks between them from /proc/cpuinfo's vendor_id at boot.
  if use amd64; then
    if use video_cards_vmware; then
      doins ndk_translation.squashfs houdini.squashfs
    elif use ndk_translation; then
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
