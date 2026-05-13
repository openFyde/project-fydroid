#!/bin/bash

cros_pre_src_prepare_patches() {
  eapply  ${ARC_BASHRC_FILESDIR}/config.patch || die
}
