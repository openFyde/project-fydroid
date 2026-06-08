cros_post_src_prepare_arcplus() {
  if [ $PV == "9999" ]; then
    return
  fi
  eapply ${ARC_BASHRC_FILESDIR}/001-disable-directly-mount-rootfs.patch
  eapply ${ARC_BASHRC_FILESDIR}/002-add-support-for-fydroid.patch
  # Stage AOSP 13 DLKM partition build.props to /run/arc/host_generated. Optional
  # entries, so this is harmless on rvc (the props simply aren't deployed there).
  eapply ${ARC_BASHRC_FILESDIR}/003-add-dlkm-props.patch
  use arc_low_profile && eapply ${FILESDIR}/lowram_profile.patch
}

cros_post_src_install_arcplus() {
  if use arcpp; then
    insinto /etc/init
    doins ${ARC_BASHRC_FILESDIR}/arc-system-mount.override
    keepdir /opt/google/containers/android/vendor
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
}
