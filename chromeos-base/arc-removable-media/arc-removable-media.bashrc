# fydroid: install the "full" removable-media profile for the Android 13 (T)
# container.
#
# Upstream src_install gates arc-removable-media-full.conf on
# android-container-rvc (Android 11). The copied ebuild only adds
# android-container-tm to IUSE (a constant); all behavior lives here so the
# ebuild stays a minimal diff that is trivial to re-sync on future uprevs. The
# rvc case is still handled by the unchanged upstream src_install.
cros_post_src_install_fydroid_tm() {
  use android-container-tm || return 0
  insinto /etc/init
  doins "${S}/arc/container/removable-media/arc-removable-media-full.conf"
}
