#!/bin/bash
CONTAINERS=/opt/google/containers/android
ROOT_IMG=${CONTAINERS}/system.raw.img
VENDOR_IMG=${CONTAINERS}/vendor.raw.img
ROOT_MNT=${CONTAINERS}/rootfs/root
VENDOR_MNT=${CONTAINERS}/vendor
OVERLAYS=/mnt/stateful_partition/unencrypted/android
CLEAN_ARC_OVERLAY=${OVERLAYS}/.clean_overlay
ro_dir=${OVERLAYS}/root
vro_dir=${OVERLAYS}/vendor
MANAGE_PIPE=/run/arc/android.manage.fifo

declare -A _PROPS_MAP=(
  ["root"]="default.prop"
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
  local md5_file="$(dirname ${ro_mnt})/.${prop_file}.md5"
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

setup_manage_pipe() {
  check_dir $(dirname $MANAGE_PIPE)
  [ -e $MANAGE_PIPE ] || mknod $MANAGE_PIPE p
}

main() {
  clean_overlay
  check_all_dirs
  mount_img $ROOT_IMG $ro_dir $ROOT_MNT
  check_storage_filecon
  mount_img $VENDOR_IMG $vro_dir $VENDOR_MNT
  /usr/sbin/arc-setup --mode=onetime-setup --log_tag=$job
  setup_manage_pipe
}

main $@
