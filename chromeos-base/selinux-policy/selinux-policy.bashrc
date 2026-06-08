# fydroid: teach selinux-policy about the Android 13 (T) ARC++ container
# (android-container-tm).
#
# Per the fydroid convention, the copied ebuild carries only constant/metadata
# changes (android-container-tm added to IUSE and DEPEND). All logic lives here
# so the ebuild stays a minimal diff that is trivial to re-sync on uprev. This
# .bashrc is sourced after the ebuild on every phase (see
# project-fydroid/profiles/base/profile.bashrc), so the variable overrides and
# function redefinitions below win over the ebuild's.

# SELinux policydb version depends on the Android release. Android 11 (R,
# android-container-rvc) and CrOS-only use 30 (the ebuild default); Android 13
# (T, android-container-tm) uses 33. Keyed off ARC_VERSION_CODENAME, which the
# arcpp-rvc / arcpp-tm profile sets per board (rvc -> rvc, tm -> tm), so this is
# switchable per board and safe at top level (no `use` needed). Replaces the
# previous unconditional SELINUX_VERSION=33 override, which broke rvc boards and
# left SECILC_ARGS_CHECK_NEVERALLOW at 30.
if [[ "${ARC_VERSION_CODENAME}" == "tm" ]]; then
  SELINUX_VERSION="33"
  SEPOLICY_FILENAME="policy.${SELINUX_VERSION}"
  SECILC_ARGS=(
    -M true -G -N -m
    -c "${SELINUX_VERSION}"
    -o "${SEPOLICY_FILENAME}"
    -f /dev/null
  )
  SECILC_ARGS_CHECK_NEVERALLOW=(
    -M true -G -m
    -c "${SELINUX_VERSION}"
    -o /dev/null
    -f /dev/null
  )
fi

# Supersets of the upstream functions: identical for rvc/vm, with the T container
# added. `use` is evaluated when these run (src_compile / src_install), where it
# is valid. Keep in sync with IUSE/DEPEND in the ebuild.
has_arc() {
  use android-container-rvc ||
  use android-container-tm ||
  use android-vm-tm ||
  use android-vm-vic ||
  use android-vm-master
}

gen_m4_flags() {
  M4_COMMON_FLAGS=()
  local arc_type="none"
  local arc_version="none"
  if use android-container-rvc; then
    arc_type="container"
    arc_version="r"
  elif use android-container-tm; then
    arc_type="container"
    arc_version="t"
  elif use android-vm-tm; then
    arc_type="vm"
    arc_version="t"
  elif use android-vm-vic; then
    arc_type="vm"
    arc_version="v"
  elif use android-vm-master; then
    arc_type="vm"
    arc_version="master"
  fi
  M4_COMMON_FLAGS+=(
    "-Darc_type=${arc_type}"
    "-Darc_version=${arc_version}"
    "-Duse_selinux_develop=$(usex selinux_develop y n)"
  )
  einfo "m4 flags: ${M4_COMMON_FLAGS[*]}"
}
