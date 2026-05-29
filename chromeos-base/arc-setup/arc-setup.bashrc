cros_post_src_prepare_arcplus() {
  if [ $PV == "9999" ]; then
    return
  fi
  eapply ${ARC_BASHRC_FILESDIR}/001-disable-directly-mount-rootfs.patch
  eapply ${ARC_BASHRC_FILESDIR}/002-add-support-for-fydroid.patch
  use arc_low_profile && eapply ${FILESDIR}/lowram_profile.patch
}

cros_post_src_install_arcplus() {
  if use arcpp; then
    insinto /etc/init
    doins ${ARC_BASHRC_FILESDIR}/arc-system-mount.override
    keepdir /opt/google/containers/android/vendor
    exeinto /usr/sbin
    doexe ${ARC_BASHRC_FILESDIR}/mount_arc_root.sh
    doexe ${ARC_BASHRC_FILESDIR}/umount_arc_root.sh
  fi
}
