#!/usr/bin/env bash
# Builds libtdjson.xcframework (device arm64 + simulator arm64/x86_64) and the
# public headers from a tdlib/td checkout. OpenSSL comes from TDLib's own
# example/ios/build-openssl.sh (pinned Python-Apple-support + patch); the
# TDLib build mirrors example/ios/build.sh for the iOS platforms only.
#
# usage: build-ios.sh <tdlib/td checkout> <output dir>
#
# Output:
#   <output dir>/libtdjson.xcframework  (each slice is libtdjson.framework)
#   <output dir>/include/td/...
#
# Environment overrides:
#   IOS_DEPLOYMENT_TARGET  minimum iOS version; without it TDLib's iOS.cmake
#                          links for the SDK version of the build machine
#
# Requires Xcode, cmake, gperf and coreutils (grealpath, used upstream).
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: $0 <tdlib/td checkout> <output dir>" >&2
  exit 2
fi

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd -P)
TD_DIR=$(cd "$1" && pwd -P)
mkdir -p "$2"
OUT_DIR=$(cd "$2" && pwd -P)

IOS_DEPLOYMENT_TARGET=${IOS_DEPLOYMENT_TARGET:-12.0}
JOBS=$(sysctl -n hw.ncpu)
WORK="$TD_DIR/example/ios/rn-build"
TD_VERSION=$(sed -nE 's/^project\(TDLib VERSION ([0-9.]+).*/\1/p' "$TD_DIR/CMakeLists.txt")
if [ -z "$TD_VERSION" ]; then
  echo "Could not read the TDLib version from $TD_DIR/CMakeLists.txt" >&2
  exit 1
fi

echo "TDLib $TD_VERSION, iOS $IOS_DEPLOYMENT_TARGET+"

# 1. Pregenerate sources (required when macOS is not built first, see example/ios/README.md).
cmake -S "$TD_DIR" -B "$TD_DIR/native-build" -DTD_GENERATE_SOURCE_FILES=ON
cmake --build "$TD_DIR/native-build" -j "$JOBS"

# 2. OpenSSL for iOS and the iOS simulator only.
cd "$TD_DIR/example/ios"
if [ ! -d third_party/openssl/iOS ] || [ ! -d third_party/openssl/iOS-simulator ]; then
  sed 's/^platforms=.*/platforms="iOS"/' build-openssl.sh > build-openssl-ios.sh
  grep -q '^platforms="iOS"$' build-openssl-ios.sh || { echo "Could not restrict build-openssl.sh to iOS" >&2; exit 1; }
  rm -rf Python-Apple-support
  bash ./build-openssl-ios.sh
fi

# 3. TDLib, one dynamic library per platform.
rm -rf "$WORK"
mkdir -p "$WORK"
for PLATFORM in OS SIMULATOR; do
  NAME=$([ "$PLATFORM" = OS ] && echo iOS || echo iOS-simulator)
  OPENSSL_DIR="$TD_DIR/example/ios/third_party/openssl/$NAME"
  cmake -S "$TD_DIR" -B "$WORK/build-$NAME" \
    -DCMAKE_TOOLCHAIN_FILE="$TD_DIR/CMake/iOS.cmake" \
    -DIOS_PLATFORM="$PLATFORM" \
    -DIOS_DEPLOYMENT_TARGET="$IOS_DEPLOYMENT_TARGET" \
    -DOPENSSL_FOUND=1 \
    -DOPENSSL_CRYPTO_LIBRARY="$OPENSSL_DIR/lib/libcrypto.a" \
    -DOPENSSL_SSL_LIBRARY="$OPENSSL_DIR/lib/libssl.a" \
    -DOPENSSL_INCLUDE_DIR="$OPENSSL_DIR/include" \
    -DOPENSSL_LIBRARIES="$OPENSSL_DIR/lib/libcrypto.a;$OPENSSL_DIR/lib/libssl.a" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$WORK/install-$NAME"
  ZERO_AR_DATE=1 cmake --build "$WORK/build-$NAME" --target install -j "$JOBS"
done

# 4. Wrap each dylib in libtdjson.framework, the layout the podspec vendors.
make_framework() {
  local install_dir=$1 framework=$2
  rm -rf "$framework"
  mkdir -p "$framework/Headers" "$framework/Modules"
  cp "$install_dir/lib/libtdjson.dylib" "$framework/libtdjson"
  install_name_tool -id @rpath/libtdjson.framework/libtdjson "$framework/libtdjson"
  rsync -a "$install_dir/include/" "$framework/Headers/"
  cat > "$framework/Modules/module.modulemap" <<'MODULEMAP'
framework module libtdjson {
  umbrella header "td/telegram/td_json_client.h"
  header "td/telegram/td_api.h"
  header "td/telegram/td_log.h"
  header "td/telegram/Client.h"
  header "td/telegram/Log.h"
  export *
  module * { export * }
}
MODULEMAP
  cat > "$framework/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>libtdjson</string>
  <key>CFBundleIdentifier</key><string>org.telegram.tdlib</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>libtdjson</string>
  <key>CFBundlePackageType</key><string>FMWK</string>
  <key>CFBundleShortVersionString</key><string>$TD_VERSION</string>
  <key>CFBundleVersion</key><string>$TD_VERSION</string>
  <key>MinimumOSVersion</key><string>$IOS_DEPLOYMENT_TARGET</string>
</dict>
</plist>
PLIST
}

make_framework "$WORK/install-iOS" "$WORK/frameworks/iOS/libtdjson.framework"
make_framework "$WORK/install-iOS-simulator" "$WORK/frameworks/iOS-simulator/libtdjson.framework"

rm -rf "$OUT_DIR/libtdjson.xcframework" "$OUT_DIR/include"
xcodebuild -create-xcframework \
  -framework "$WORK/frameworks/iOS/libtdjson.framework" \
  -framework "$WORK/frameworks/iOS-simulator/libtdjson.framework" \
  -output "$OUT_DIR/libtdjson.xcframework"
mkdir -p "$OUT_DIR/include"
rsync -a "$WORK/install-iOS/include/" "$OUT_DIR/include/"

# 5. Check what we produced.
"$SCRIPT_DIR/check-ios.sh" "$OUT_DIR" "$IOS_DEPLOYMENT_TARGET"

echo "iOS build done: $OUT_DIR (TDLib $TD_VERSION, iOS $IOS_DEPLOYMENT_TARGET+)"
