# Copyright (c) 2018 The Fyde OS Authors. All rights reserved.
# Distributed under the terms of the BSD

EAPI="7"

DESCRIPTION="empty project"
HOMEPAGE="http://fydeos.com"

LICENSE="BSD-Google"
SLOT="0"
KEYWORDS="amd64 arm64"
IUSE="fake-camera arc-debug fydroid android-container-rvc android-container-tm"
REQUIRED_USE="
  || ( android-container-rvc android-container-tm )
"

RDEPEND="
  fydroid? (
    chromeos-base/arc-removable-media
    chromeos-base/arc-obb-mounter
    chromeos-base/arc-common-scripts
    arc-debug? ( chromeos-base/arc-sslh-init )
    chromeos-base/fydeos-arc-kcm
    chromeos-base/arc-appfuse
    chromeos-base/arc-myfiles
    chromeos-base/arc-file-syncer
    chromeos-base/arc-setup
    android-container-rvc? ( chromeos-base/android-container-rvc )
    android-container-tm? ( chromeos-base/android-container-tm )
    chromeos-base/arc-base
    chromeos-base/arc-adbd
    chromeos-base/virtual-file-provider
    chromeos-base/arc-media-profiles-default
    virtual/arc-hardware-features
    chromeos-base/arc-apk-cache
    chromeos-base/arc-keymaster
    chromeos-base/midis
    fake-camera?  ( chromeos-base/fake-camera-config )
    sys-fs/quota
    )
"

DEPEND="${RDEPEND}"
