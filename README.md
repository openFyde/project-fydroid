# project-fydroid

ChromiumOS overlay that integrates **fydroid-rt** — an open-source Android
container runtime — into OpenFydeOS boards.

## What is fydroid-rt?

fydroid-rt is an open source Android container runtime for Chrome OS,
replacing Google's deprecated ARC++.

ARC++ ran Android inside a lightweight Linux container on Chromebooks.
Google replaced it with ARCVM (a full VM), which requires more memory and
CPU — leaving millions of older Chromebooks unable to run Android apps.
fydroid-rt brings back the container approach by rebuilding the runtime
from AOSP 11 source.

## What this overlay provides

- **`chromeos-base/android-container-rvc`** — the AOSP 11-derived container
  image (system + vendor partitions, sepolicy artefacts). Refreshed from an
  AOSP build via `files/update_from_aosp.sh`.
- **`chromeos-base/arc-base`, `arc-setup`, `arc-user-env`** — ARC runtime
  glue: container bring-up, namespace setup, user-session bindings.
- **`chromeos-base/cros-camera`, `chromeos-base/fake-camera`,
  `chromeos-base/fake-camera-config`** — camera HAL bridging between Chrome
  and the Android container.
- **`chromeos-base/fydeos-arc-kcm`** — Kerberos credentials bridge.
- **`virtual/cheets`, `virtual/fydroid`, `virtual/arc-hardware-features`** —
  meta-packages pulled in by the board target.
- **Profiles** — `profiles/{arm64,amd64}/arcpp-rvc/` provide the per-arch
  profile chain a board overlay extends.

## Adding fydroid-rt to a board

Two edits on the board overlay.

### 1. Extend the profile chain — `profiles/base/parent`

Add the fydroid profile line matching your board's architecture **after**
the rest of the chain (so fydroid profile defaults can override base ones):

```
# arm64 board:
fydroid:arm64/arcpp-rvc

# amd64 board:
fydroid:amd64/arcpp-rvc
```

### 2. Enable the USE flag — `make.conf`

Add the `fydroid` USE flag (and any companion flags the project requires):

```
USE="${USE} fydroid fake-camera"
```

## Reference: `overlay-arm64-openfyde_vmware`

`overlay-arm64-openfyde_vmware/` is a complete, working integration of
this overlay onto an arm64 board. The two relevant pieces are:

```
profiles/base/parent:
  chromiumos:default/linux/arm64/10.0/chromeos/little-endian
  openfyde:base
  vmware:base
  fydroid:arm64/arcpp-rvc            <-- inherits this overlay's profile

make.conf:
  USE="${USE} fydroid fake-camera"   <-- enables the fydroid feature
```

Mirror that layout in your new board overlay and `setup_board` /
`cros build-packages` will pick up the fydroid runtime automatically.

## Refreshing the AOSP-derived bits

After rebuilding AOSP 11 (`m systemrawimage vendorrawimage`):

```sh
cd chromeos-base/android-container-rvc/files
./update_from_aosp.sh <aosp-root> [product]
```

The script copies the system/vendor sepolicy CIL files and the merged
`arc_file_contexts` into this overlay, ready to be re-emerged.

## Overlay metadata

```
repo-name      = fydroid
masters        = portage-stable chromiumos eclass-overlay openfyde
profile-formats = portage-2 profile-default-eapi
```

So `project-fydroid` sits on top of `openfyde` (and the standard CrOS
masters) and is itself a master to the per-board overlay you're building.
