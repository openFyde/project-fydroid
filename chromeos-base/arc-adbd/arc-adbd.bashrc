#!/bin/bash

cros_post_src_install_adbd() {

  insinto /etc/init
  doins ${ARC_BASHRC_FILESDIR}/arc-adbd.override
}
