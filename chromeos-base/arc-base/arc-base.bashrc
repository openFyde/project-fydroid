#!/bin/bash

cros_pre_src_prepare_patches() {
  # For the Android 13 (T) container, move the product/system_ext build.prop
  # bind destinations into etc/ to match AOSP 12+ partition layout. Applied
  # first (only rewrites strings, no line-count change) so config.patch below
  # still matches its own line numbers. Keyed off ARC_VERSION_CODENAME (set per
  # board by the arcpp-rvc / arcpp-tm profile) rather than `use`, since arc-base
  # does not carry the container-version flag in IUSE.
  if [[ "${ARC_VERSION_CODENAME}" == "tm" ]]; then
    eapply "${ARC_BASHRC_FILESDIR}/config-tm.patch" || die
  fi
  eapply  ${ARC_BASHRC_FILESDIR}/config.patch || die
  # Dual native bridge: bind the translator squashfs that mount_arc_root.sh
  # loop-mounted at /opt/google/containers/android/nb into the container at
  # /vendor/nb. Which image that is comes from the houdini / ndk_translation USE
  # flag on a physical board, and from the host CPU on vmware (which installs
  # both). arc-setup's pre-chroot hook binds the guest ARM ISA dirs from it.
  # See device/fydeos/docs/native-bridge-dual-squashfs.md.
  # Only the fydroid containers (tm/cb) ship the translator squashfs. The stock
  # Android 11 (rvc) image bakes houdini into /system, and its mount_arc_root.sh
  # never populates .../nb; run_oci fails the whole container start on a
  # missing bind source, so rvc boards must not get this mount.
  if [[ "${ARC_VERSION_CODENAME}" == "tm" || "${ARC_VERSION_CODENAME}" == "cb" ]]; then
    eapply  ${ARC_BASHRC_FILESDIR}/004-add-native-bridge-mount.patch || die
  fi
  # Bind the board's own media_codecs*.xml over the ones baked into the prebuilt
  # vendor.raw.img. Opt-in per board via ARC_BOARD_MEDIA_CODEC in the board's
  # profiles/base/make.defaults, because run_oci fails a bind whose source is
  # missing: only boards shipping chromeos-base/arc-codec-<board> (which installs
  # all three files to /usr/share/arc/media_codec/) may set it. Applied last so
  # it patches the final state of the mounts array.
  if [[ -n "${ARC_BOARD_MEDIA_CODEC}" ]]; then
    eapply "${ARC_BASHRC_FILESDIR}/005-add-media-codec-mounts.patch" || die
  fi
}
