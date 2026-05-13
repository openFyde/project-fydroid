#!/bin/bash

cros_pre_src_prepare_patches() {
  if [ $PV != '9999' ]; then
    eapply "${ARC_BASHRC_FILESDIR}/0001-add-camera-num-for-wechat-and-change-facing-for-android.patch"
  fi
}
