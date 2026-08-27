#!/bin/bash
ROOT_MNT=/opt/google/containers/android/rootfs/root
VENDOR_MNT=/opt/google/containers/android/vendor
# Native-bridge translator squashfs (mount_arc_root.sh picks which image to
# loop-mount here). Dropped on stop so a restart re-runs the CPU-based choice
# instead of inheriting the previous mount.
NB_MNT=/opt/google/containers/android/nb
ro_dir=/mnt/stateful_partition/unencrypted/android/root
vro_dir=/mnt/stateful_partition/unencrypted/android/vendor
rw_dir=${ro_dir}_rw
vrw_dir=${vro_dir}_rw

main() {
  local job=$1
  /usr/sbin/arc-setup --mode=onetime-stop --log_tag=$job
  umount $NB_MNT
  umount $VENDOR_MNT
  umount $vrw_dir
  umount $vro_dir
  umount $ROOT_MNT
  umount $rw_dir
  umount $ro_dir
}

main $@
