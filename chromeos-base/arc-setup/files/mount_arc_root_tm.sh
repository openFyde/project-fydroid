#!/bin/bash
# Android 13 (T) variant of mount_arc_root.sh. Identical to the rvc script except
# it also sets up a cgroup v2 hierarchy for the container (see setup_cgroup2).
# Installed as /usr/sbin/mount_arc_root.sh only on tm boards (see arc-setup.bashrc).
CONTAINERS=/opt/google/containers/android
ROOT_IMG=${CONTAINERS}/system.raw.img
VENDOR_IMG=${CONTAINERS}/vendor.raw.img
# ARM-on-x86 translator image. A physical amd64 board installs exactly one, under
# the neutral name native_bridge.squashfs (picked at build time by the houdini /
# ndk_translation USE flag). vmware installs both under their own names instead,
# because one image boots on Intel and AMD hosts alike; pick_native_bridge_img
# chooses between them from the running CPU.
NB_IMG=${CONTAINERS}/native_bridge.squashfs
NDK_IMG=${CONTAINERS}/ndk_translation.squashfs
HOUDINI_IMG=${CONTAINERS}/houdini.squashfs
ROOT_MNT=${CONTAINERS}/rootfs/root
VENDOR_MNT=${CONTAINERS}/vendor
# Standalone mount point for the native-bridge squashfs. It must NOT live under
# VENDOR_MNT: adding a child mount there makes run_oci's non-recursive MS_BIND of
# /vendor into the container's user namespace fail with EINVAL (a mount with
# locked child mounts can't be bind-mounted non-recursively). config.json binds
# this into the container at /vendor/nb instead.
NB_MNT=${CONTAINERS}/nb
OVERLAYS=/mnt/stateful_partition/unencrypted/android
CLEAN_ARC_OVERLAY=${OVERLAYS}/.clean_overlay
ro_dir=${OVERLAYS}/root
vro_dir=${OVERLAYS}/vendor

# Android 13 (T) requires a cgroup v2 hierarchy for libprocessgroup
# (createProcessGroup / app freezing). The ChromeOS host runs cgroup v1, so we
# mount a SEPARATE v2 (unified) hierarchy here that coexists with v1 — v1 keeps
# all resource controllers (cpu/cpuset/freezer/... that powerd, resourced, Chrome
# and crosvm depend on). We only MOUNT it: libcontainer (patched for cgroup v2)
# then creates the per-container delegated cgroup under it, places the container
# in it, and Android mounts cgroup2 at /sys/fs/cgroup itself with its cgroup
# namespace rooted in that delegated cgroup.
CGROUP2_ROOT=/run/arc/cgroup

# Signature file per read-only image, used by md5_verify to detect image
# updates (and only then reset the writable overlay). Android 13 (T) removed
# /default.prop from the root image, so root uses system/build.prop instead --
# with the old entry, md5_verify failed on every boot and wiped root_up each
# time, discarding anything injected into the overlay (e.g. GApps).
declare -A _PROPS_MAP=(
  ["root"]="system/build.prop"
  ["vendor"]="build.prop"
  )

job=$1

ALLDIRS=( $ro_dir $vro_dir )

die() {
  echo "Error:" $@
  logger -t $job "Error:" $@
  exit 1
}

check_dir() {
  [ -d $1 ] || mkdir -p $1
}

get_context() {
  local target=$1
  local context=$(getfilecon $target)
  if [ $? -eq 0 ]; then
    echo $context | awk '{print $2}';
  fi
}

get_uid_gid() {
  stat -c "%u:%g" $1
}

check_mnt() {
  local mnt_path=$1
  mount |grep $mnt_path 2>&1 >/dev/null
  [ $? -ne 0 ]
}

check_storage_filecon() {
  local storage="${ro_dir}_rw/storage"
  if [ -d $storage ]; then
    if [ -z "$(ls -alhZd $storage | grep storage_file)" ]; then
      setfilecon u:object_r:storage_file:s0 $storage
    fi
  fi
}

check_all_dirs() {
  for folder in ${ALLDIRS[*]}; do
    check_dir $folder
    check_dir ${folder}_up
    check_dir ${folder}_work
    check_dir ${folder}_rw
  done
}

clean_overlay_folders() {
  local folder=$1
  rm -rf ${folder}_up ${folder}_work ${folder}_rw 2>/dev/null || true
  mkdir -p ${folder}_up ${folder}_work ${folder}_rw
  logger -t $job "clean overlay folders for $folder by $2"
}

clean_overlay() {
  if [ -f $CLEAN_ARC_OVERLAY ]; then
    rm -rf $CLEAN_ARC_OVERLAY 2>/dev/null || true
    for folder in ${ALLDIRS[*]}; do
      clean_overlay_folders $folder "clean_overlay"
    done
  fi
}

md5_verify() {
  local ro_mnt=$1
  local prop_file=${_PROPS_MAP[$(basename $ro_mnt)]}
  # Flatten any path separators for the sidecar name (system/build.prop ->
  # .root_system_build.prop.md5); prefixing the mount name also keeps root's
  # sidecar distinct from vendor's .build.prop.md5.
  local md5_file="$(dirname ${ro_mnt})/.$(basename $ro_mnt)_${prop_file//\//_}.md5"
  prop_file="${ro_mnt}/$prop_file"
  if ! md5sum -c --status $md5_file 2>/dev/null; then
    md5sum $prop_file > $md5_file
    clean_overlay_folders $ro_mnt "md5sum"
  fi
}

mount_img() {
  local img=$1
  local lower=$2
  local tar_mnt=$3
  [ -f $img ] || die "no $img found."
  check_mnt $tar_mnt || die "$tar_mnt is already mounted."
  check_mnt ${lower}_rw || die "${lower}_rw is already mounted."
  check_mnt $lower || die "$lower is already mounted."
  mount $img $lower
  md5_verify $lower
  file_con=$(get_context $lower)
  uid_gid=$(get_uid_gid $lower)
  if [ -n "$file_con" ]; then
    setfilecon $file_con ${lower}_up ${lower}_work ${lower}_rw
  fi
  if [ "$uid_gid" != "$(get_uid_gid ${lower}_rw)" ]; then
    chown $uid_gid ${lower}_up ${lower}_work ${lower}_rw
  fi

  # overlayfs of kernel version < v4.20 doesn't support options "index=off,metacopy=off"
  mount -t overlay overlay -o index=off,metacopy=off,lowerdir=${lower},upperdir="${lower}_up",workdir="${lower}_work" ${lower}_rw || \
    mount -t overlay overlay -o lowerdir=${lower},upperdir="${lower}_up",workdir="${lower}_work" ${lower}_rw || die "Cannot mount ${lower}_rw"

  mount -B ${lower}_rw $tar_mnt || die "Cannot bind mount ${lower}_rw to $tar_mnt"
}

# Echo the translator squashfs to mount, or nothing if this board ships none.
#
# Boards that install both images (vmware) cannot have the translator chosen at
# build time: the same image boots on whatever CPU the VM host happens to have,
# and the two translators are not interchangeable -- houdini is Intel-only and
# SIGTRAPs on AMD, while ndk_translation runs on both but is slower on Intel. So
# decide here, from the CPU we actually booted on, before anything looks at the
# mount. Anything that is not GenuineIntel gets ndk_translation: it is the one
# that cannot crash, so it is also the right answer for an unknown vendor_id.
pick_native_bridge_img() {
  if [ -f "$NDK_IMG" ] && [ -f "$HOUDINI_IMG" ]; then
    local vendor=$(awk -F': ' '/^vendor_id/ { print $2; exit }' /proc/cpuinfo)
    if [ "$vendor" = "GenuineIntel" ]; then
      echo "$HOUDINI_IMG"
    else
      echo "$NDK_IMG"
    fi
    return 0
  fi
  [ -f "$NB_IMG" ] && echo "$NB_IMG"
  return 0
}

# ARM native bridge: loop-mount the selected translator squashfs at the
# standalone NB_MNT. config.json then BIND-mounts NB_MNT into the container at
# /vendor/nb. The loop mount must happen here, not via a config.json loop entry:
# a config.json loop mount runs in the outer namespace before /vendor is bound,
# so it lands on the empty system-image /vendor stub and run_oci creates
# /vendor/nb as a placeholder file ("Not a directory"). NB_MNT is deliberately
# outside VENDOR_MNT (see NB_MNT comment). No-op on boards that ship no
# translator image. Runs before arc-setup, which reads back what got mounted here
# to decide the native bridge type (IdentifyBinaryTranslationType).
# See device/fydeos/docs/native-bridge-dual-squashfs.md.
mount_native_bridge() {
  local img=$(pick_native_bridge_img)
  [ -n "$img" ] || return 0
  check_mnt "$NB_MNT" || return 0
  check_dir "$NB_MNT"
  mount -o loop,ro,nodev "$img" "$NB_MNT" || die "cannot mount $img at $NB_MNT"
  logger -t $job "native bridge: mounted $(basename $img) at $NB_MNT"
}

# Mount the cgroup v2 (unified) hierarchy for the container. libcontainer creates
# and delegates the per-container cgroup under it (see libcontainer's cgroup v2
# patch); here we only provide the mount. Coexists with the host's cgroup v1.
setup_cgroup2() {
  check_dir $CGROUP2_ROOT
  if check_mnt $CGROUP2_ROOT; then
    # nsdelegate makes the container's cgroup namespace a delegation boundary.
    mount -t cgroup2 none $CGROUP2_ROOT -o nsdelegate,nosuid,nodev,noexec \
      || die "cannot mount cgroup2 at $CGROUP2_ROOT"
  fi
}

main() {
  clean_overlay
  check_all_dirs
  mount_img $ROOT_IMG $ro_dir $ROOT_MNT
  check_storage_filecon
  mount_img $VENDOR_IMG $vro_dir $VENDOR_MNT
  mount_native_bridge
  /usr/sbin/arc-setup --mode=onetime-setup --log_tag=$job
  setup_cgroup2
}

main $@
