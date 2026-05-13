# Copyright (c) 2018 The Fyde OS Authors. All rights reserved.
# Distributed under the terms of the BSD

EAPI="7"

inherit user


DESCRIPTION="empty project"
HOMEPAGE="http://fydeos.com"

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="arm64 amd64"
IUSE="video_cards_rockchip video_cards_vmware"

REQUIRED_USE="
  arm64? (
    || ( video_cards_rockchip video_cards_vmware )
  )
"


RDEPEND="chromeos-base/arc-user-env"

DEPEND="${RDEPEND}"

FTP_GITLAB_BASE_URI="ftp://ftp:ftp@ftp.fydeos.xyz/gitlab/"
RESTRICT+=" mirror network-sandbox"

FYDEBASE_URI="ftp://ftp:ftp@ftp.fydeos.xyz/${PN}"
APPLEVM_URI="${FYDEBASE_URI}/${PN}-applevm-${PV}.tar.gz"
RK3588_URI="${FYDEBASE_URI}/${PN}-rk3588-${PV}.tar.gz"

SRC_URI="
  arm64? (
    video_cards_vmware? ( ${APPLEVM_URI} )
    video_cards_rockchip? ( ${RK3588_URI} )
  )
"
S="${WORKDIR}"

pkg_setup() {
  enewgroup android-root
  enewuser android-root
}

src_install() {
  local image_src=${S}
  insinto /etc/selinux/intermediates
  doins ${FILESDIR}/*.cil ${FILESDIR}/arc_file_contexts
  insinto /opt/google/containers/android
  doins system.raw.img vendor.raw.img
  keepdir /opt/google/containers/android/rootfs/root
  keepdir /opt/google/containers/android/rootfs/android-data
  fowners android-root:android-root /opt/google/containers/android/rootfs
  fowners android-root:android-root /opt/google/containers/android/rootfs/root
  fowners android-root:android-root /opt/google/containers/android/rootfs/android-data
  fperms 755 /opt/google/containers/android/rootfs/root
  fperms 500 /opt/google/containers/android/rootfs/android-data
  fperms 500 /opt/google/containers/android/rootfs
}
