#!/usr/bin/env bash
# Checks an iOS TDLib build before it replaces the shipped binaries.
#
# usage: check-ios.sh <dir with libtdjson.xcframework and include/> <minimum iOS version>
#
# - device slice is arm64, simulator slice is arm64 + x86_64
# - every architecture is linked for the expected platform and minimum iOS
#   version (arm64 simulator slices cannot go below iOS 14.0)
# - install name matches the framework layout the podspec vendors
# - Info.plist MinimumOSVersion matches the binaries
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: $0 <dir> <minimum iOS version>" >&2
  exit 2
fi

DIR=$1
MIN_IOS=$2
XC="$DIR/libtdjson.xcframework"
FAILED=0

fail() {
  echo "FAIL: $*" >&2
  FAILED=1
}

version_max() {
  printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1
}

check_slice() {
  local slice=$1 want_archs=$2 want_platform=$3
  local framework="$XC/$slice/libtdjson.framework"
  local binary="$framework/libtdjson"
  if [ ! -f "$binary" ]; then
    fail "$binary is missing"
    return
  fi

  local archs
  archs=$(lipo -archs "$binary" | tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/ $//')
  [ "$archs" = "$want_archs" ] || fail "$slice: architectures '$archs', expected '$want_archs'"

  local arch info platform minos want_minos id
  for arch in $archs; do
    info=$(vtool -arch "$arch" -show-build "$binary")
    platform=$(awk '$1 == "platform" {print $2; exit}' <<<"$info")
    # LC_BUILD_VERSION has "minos"; the older LC_VERSION_MIN_* has "version".
    minos=$(awk '$1 == "minos" || $1 == "version" {print $2; exit}' <<<"$info")
    want_minos=$MIN_IOS
    if [ "$want_platform" = IOSSIMULATOR ] && [ "$arch" = arm64 ]; then
      want_minos=$(version_max "$MIN_IOS" 14.0)
    fi
    if [ -n "$platform" ] && [ "$platform" != "$want_platform" ]; then
      fail "$slice ($arch): platform $platform, expected $want_platform"
    fi
    [ "$minos" = "$want_minos" ] || fail "$slice ($arch): minimum iOS '$minos', expected $want_minos"
    echo "$slice ($arch): ${platform:-legacy load command}, minimum iOS $minos"

    id=$(otool -arch "$arch" -D "$binary" | tail -1)
    [ "$id" = "@rpath/libtdjson.framework/libtdjson" ] || fail "$slice ($arch): install name '$id'"
  done

  local plist_min
  plist_min=$(/usr/libexec/PlistBuddy -c 'Print :MinimumOSVersion' "$framework/Info.plist" 2>/dev/null || true)
  [ "$plist_min" = "$MIN_IOS" ] || fail "$slice: Info.plist MinimumOSVersion '$plist_min', expected $MIN_IOS"
}

check_slice ios-arm64 "arm64" IOS
check_slice ios-arm64_x86_64-simulator "arm64 x86_64" IOSSIMULATOR
[ -f "$DIR/include/td/telegram/td_json_client.h" ] || fail "$DIR/include/td/telegram/td_json_client.h is missing"

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi
echo "iOS build OK"
