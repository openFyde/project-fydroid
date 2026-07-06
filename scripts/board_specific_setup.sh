CHROMEOS_ARC_VERSION=11931109

setup_arc_version() {
  local version=$(grep ro.build.version.sdk /build/$BOARD/usr/share/arc{,vm}/properties/build.prop 2>/dev/null)
  export CHROMEOS_ARC_ANDROID_SDK_VERSION=${version#*=}
}

setup_arc_version
