# Copyright (c) 2017 The Flint OS Authors. All rights reserved.
# Distributed under the terms of the GNU General Public License v2

EAPI="7"

inherit user appid
DESCRIPTION="Create users for arc services"
HOMEPAGE="http://www.fydeos.io"

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="amd64 arm64"

IUSE="
    video_cards_rockchip
    video_cards_vmware
    arc-vulkan-ui
    "

S="${WORKDIR}"

RDEPEND="
    media-fonts/croscorefonts
    "

DEPEND="${RDEPEND}"

get_source_dir() {
  local source_dir=${FILESDIR}
  if use amd64 ; then
    source_dir="${source_dir}/amd64"
  else
    if use video_cards_rockchip; then
      source_dir="${source_dir}/fydetab"
    elif use video_cards_vmware; then
      source_dir="${source_dir}/arm64_vmware"
    else
      source_dir="${source_dir}/arm64"
    fi
  fi

  echo "$source_dir"
}

src_compile() {
  local source_dir=$(get_source_dir)
  local current_time=$(date "+%s")
  local arc_dir=arc
  einfo "source_dir:${source_dir}"
}

src_install() {
    local source_dir=$(get_source_dir)
    local arc_dir=arc
    insinto /etc
    doins -r ${source_dir}/etc/*
    insinto /usr/share
    [ -d ${source_dir}/usr/share ] && doins -r ${source_dir}/usr/share/*
}

pkg_preinst() {
  enewuser cdm-oemcrypto
  enewgroup cdm-oemcrypto
}
