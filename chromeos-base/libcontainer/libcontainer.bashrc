cros_post_src_prepare_fydroid_cgroup_v2() {
  if [ "$PV" == "9999" ]; then
    return
  fi
  # cgroup v2 (unified) support is only needed by the Android 13 (T) container.
  # The patch is also runtime-gated (no-op unless /run/arc/cgroup is mounted),
  # but only apply it on tm boards to keep rvc byte-identical to upstream.
  if [[ "${ARC_VERSION_CODENAME}" == "tm" ]]; then
    eapply "${ARC_BASHRC_FILESDIR}/001-cgroup-v2-support.patch"
  fi
}
