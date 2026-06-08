# Copyright 2019 The ChromiumOS Authors
# Distributed under the terms of the GNU General Public License v2

if [[ -z ${_ARC_BUILD_CONSTANTS_ECLASS} ]]; then
_ARC_BUILD_CONSTANTS_ECLASS=1

# USE flags corresponding to different container versions.
# NOTE(fydroid): forked from chromiumos-overlay to add android-container-tm
# (ARC++ container for Android 13 / T). Kept as a fydroid-local override so the
# new flag is a legal member of ANDROID_CONTAINER_VERS for ebuilds resolved in
# the fydroid repo. Eclasses resolve from a repo + its masters one-directionally,
# so chromiumos-overlay consumers (e.g. ureadahead, vm_host_tools) must be
# copy+masked into project-fydroid to pick up this override.
ANDROID_CONTAINER_VERS=(
	android-container-pi
	android-container-rvc
	android-container-tm
)

# USE flags corresponding to different VM versions.
ANDROID_VM_VERS=(
	android-vm-sc
	android-vm-tm
	android-vm-vic
	android-vm-master
)

IUSE="arcpp arcvm"
IUSE="${IUSE} arcvm_dlc"
IUSE="${IUSE} cheets"
IUSE="${IUSE} ${ANDROID_CONTAINER_VERS[*]}"
IUSE="${IUSE} ${ANDROID_VM_VERS[*]}"

REQUIRED_USE="
	cheets? (
		|| ( arcpp arcvm )
		arcpp? ( ^^ ( ${ANDROID_CONTAINER_VERS[*]} ) )
		arcvm? ( ^^ ( ${ANDROID_VM_VERS[*]} ) )
	)
	!cheets? ( !arcpp !arcvm )
	!arcpp? ( ${ANDROID_CONTAINER_VERS[*]/#/!} )
	!arcvm? ( ${ANDROID_VM_VERS[*]/#/!} )
"

# @FUNCTION: arc-build-constants-configure
# @DESCRIPTION:
# Configures ARC variables for container or VM build:
# - ARC_PREFIX: Path to root directory of ARC installation relative to sysroot.
# - ARC_VM_PREFIX: Path to root directory of ARCVM installation relative to sysroot.
# - ARC_CONTAINER_PREFIX: Path to root directory of ARC++ installation relative to sysroot.
# - ARC_VENDOR_DIR: Path to install directory for /vendor files relative to sysroot.
# - ARC_VM_VENDOR_DIR: Path to install directory for /vendor files relative to sysroot for ARCVM.
# - ARC_CONTAINER_VENDOR_DIR: Path to install directory for /vendor files relative to sysroot for ARC++.
# - ARC_ETC_DIR: Path to install directory for /etc files relative to sysroot.
# - ARC_VM_ETC_DIR: Path to install directory for /etc files relative to sysroot for ARCVM.
# - ARC_CONTAINER_ETC_DIR: Path to install directory for /etc files relative to sysroot for ARC++.
# - ARC_VERSION_CODENAME: Selected Android version.
arc-build-constants-configure() {
	if ! use cheets; then
		# ARC is unavailable when the cheets flag is not set.
		return
	fi

	# Use only in packages that are specific to either ARC++ or ARCVM.
	ARC_VM_PREFIX="/opt/google/vms/android"
	ARC_CONTAINER_PREFIX="/opt/google/containers/android"

	# To avoid the limited rootfs size problem on the reven board,
	# install the ARC image on a temporary path before packaging it
	# into the DLC image. /build/rootfs is a temporary rootfs path
	# that will not be copied to the actual root partition.
	if use arcvm_dlc; then
		ARC_VM_PREFIX="/build/rootfs/android_tmp"
	fi

	if use arcvm; then
		ARC_PREFIX="${ARC_VM_PREFIX}"
	elif use arcpp; then
		ARC_PREFIX="${ARC_CONTAINER_PREFIX}"
	else
		die "USE=arcvm or USE=arcpp is required"
	fi

	# Always finalize *_DIR's only after setting the PREFIX*'s to allow for
	# interposition of the locations.
	ARC_VENDOR_DIR="/build/rootfs${ARC_PREFIX}/vendor"
	ARC_ETC_DIR="/build/rootfs${ARC_PREFIX}/etc"

	ARC_VM_VENDOR_DIR="/build/rootfs${ARC_VM_PREFIX}/vendor"
	ARC_VM_ETC_DIR="/build/rootfs${ARC_VM_PREFIX}/etc"

	ARC_CONTAINER_VENDOR_DIR="/build/rootfs${ARC_CONTAINER_PREFIX}/vendor"
	ARC_CONTAINER_ETC_DIR="/build/rootfs${ARC_CONTAINER_PREFIX}/etc"
}

fi
