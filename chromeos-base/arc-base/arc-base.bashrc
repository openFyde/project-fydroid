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
  # Dual native bridge: loop-mount the CPU/USE-selected translator squashfs
  # (installed as /opt/google/containers/android/native_bridge.squashfs) into the
  # container at /vendor/nb. arc-setup's pre-chroot hook binds the guest ARM ISA
  # dirs from it. See device/fydeos/docs/native-bridge-dual-squashfs.md.
  eapply  ${ARC_BASHRC_FILESDIR}/004-add-native-bridge-mount.patch || die
}
