cros_post_src_prepare_arcplus() {
  if [ $PV == "9999" ]; then
    return
  fi
  eapply ${ARC_BASHRC_FILESDIR}/001-disable-directly-mount-rootfs.patch
  eapply ${ARC_BASHRC_FILESDIR}/002-add-support-for-fydroid.patch
  # Stage AOSP 13 DLKM partition build.props to /run/arc/host_generated. Optional
  # entries, so this is harmless on rvc (the props simply aren't deployed there).
  eapply ${ARC_BASHRC_FILESDIR}/003-add-dlkm-props.patch
  # Dual native bridge: houdini (USE=houdini, Intel) / ndk_translation
  # (USE=ndk_translation, AMD) are shipped as a squashfs that run_oci mounts at
  # /vendor/nb (see arc-base config.json). Make ndk selection work with that
  # symlink-only rootfs layout and bind the guest ARM ISA dirs from /vendor/nb.
  # Supersedes 002's in-rootfs houdini arm bind. See
  # device/fydeos/docs/native-bridge-dual-squashfs.md.
  eapply ${ARC_BASHRC_FILESDIR}/004-add-native-bridge-squashfs.patch
  # Runtime graphics selection: one amd64 image ships on both Intel and AMD
  # boards, so arc-prepare-host-generated-dir detects the primary GPU (boot_vga)
  # and appends the GPU props (ro.hardware.vulkan, and AMD's zink GL override)
  # to build.prop before the container starts, instead of baking them in.
  # Intel's anv-vs-hasvk-vs-none Vulkan split is also decided there from the
  # PCI device id (frozen Gen4-8 id tables from mesa's pci_ids headers).
  eapply ${ARC_BASHRC_FILESDIR}/005-arc-runtime-graphics-props.patch
  # Sync identity props (ro.build.display.id + system/vendor incremental) from
  # the mounted container images into the host-generated masks, so About and
  # getprop report the installed image, not the arc-user-env snapshot.
  eapply ${ARC_BASHRC_FILESDIR}/006-arc-image-identity-props.patch
  # Keep the dexopt cache across boots on AOSP 13. packages.xml is Android
  # Binary XML, but the ABX reader was gated on USE_ARCVM, so the container
  # parsed it as text and never found a fingerprint; and AOSP 12+ stores
  # PackagePartitions.FINGERPRINT (a digest over the per-partition fingerprints)
  # there, which is not comparable with ro.build.fingerprint and cannot be
  # recomputed before the image is mounted. Either way every boot looked like
  # the first boot after an update, so /data/dalvik-cache and every
  # /data/app/*/oat were moved aside on each boot and no compiled code survived.
  # OTA detection for the digest case is left to PackageManagerService.
  eapply ${ARC_BASHRC_FILESDIR}/007-keep-dexopt-cache-on-aosp13.patch
  # Wait for patchpanel before giving up on ARC networking. patchpanel starts
  # with system-services, but boot-continue runs when the user session starts,
  # so with auto sign-in the single ArcStartup call could reach D-Bus before
  # patchpanel did, and the container then had no network for the whole
  # session. Retry for up to 10 s instead.
  eapply ${ARC_BASHRC_FILESDIR}/009-wait-for-patchpanel-before-arc-network-startup.patch
  # Render Android on an NVIDIA dGPU when NVK can drive it (Turing+ on nouveau),
  # even when an Intel iGPU drives the panel and keeps Chrome. Emits
  # drm.gpu.vendor_name=nouveau so Mesa EGL and minigbm gralloc both take the
  # nouveau render node, plus ro.hardware.vulkan=nouveau and the zink props.
  # Detected from sysfs, because arc-prepare-host-generated-dir has no /dev/dri.
  eapply ${ARC_BASHRC_FILESDIR}/010-arc-render-android-on-nvk-dgpu.patch
  use arc_low_profile && eapply ${FILESDIR}/lowram_profile.patch
}

cros_post_src_install_arcplus() {
  if use arcpp; then
    insinto /etc/init
    doins ${ARC_BASHRC_FILESDIR}/arc-system-mount.override
    keepdir /opt/google/containers/android/vendor
    # Mount point for the native-bridge translator squashfs (mount_arc_root_tm.sh
    # loop-mounts it here; config.json binds it into the container /vendor/nb).
    # Kept outside .../vendor so the /vendor bind stays childless (else its
    # non-recursive MS_BIND into the user namespace fails EINVAL).
    keepdir /opt/google/containers/android/nb
    exeinto /usr/sbin
    # Android 13 (T) uses a variant of mount_arc_root.sh that also sets up the
    # container's cgroup v2 hierarchy (and drops the unused android.manage.fifo).
    # Installed under the same path so arc-system-mount.override is unchanged.
    if [[ "${ARC_VERSION_CODENAME}" == "tm" ]]; then
      newexe ${ARC_BASHRC_FILESDIR}/mount_arc_root_tm.sh mount_arc_root.sh
    else
      doexe ${ARC_BASHRC_FILESDIR}/mount_arc_root.sh
    fi
    doexe ${ARC_BASHRC_FILESDIR}/umount_arc_root.sh
  fi
  # NOTE: the /usr/share/arc-setup/intel_hasvk marker formerly installed here
  # (from USE=video_cards_i965) is gone: it pinned EVERY device of an image to
  # hasvk, wrong on Gen9+ for images spanning several Intel generations (slim
  # carries i965 in VIDEO_CARDS for Gen4-7 support). Patch 005 now classifies
  # anv/hasvk/none at runtime from the primary GPU's PCI device id.
}
