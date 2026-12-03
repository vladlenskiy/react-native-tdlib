#!/usr/bin/env bash
# Builds libtdjni.so (TDLib's Java interface) and the matching Java sources
# from a tdlib/td checkout, using TDLib's own example/android scripts.
#
# usage: build-android.sh <tdlib/td checkout> <output dir>
#
# Output:
#   <output dir>/libs/<abi>/libtdjni.so
#   <output dir>/java/org/drinkless/tdlib/{Client,TdApi}.java
#
# Environment overrides:
#   ABIS                 space-separated ABIs (default: the ones this package ships)
#   ANDROID_NDK_VERSION  NDK r28+ aligns 64-bit libraries to 16 KB pages, which
#                        Google Play requires for apps targeting Android 15+
#   ANDROID_API_LEVEL    minimum API level the library is linked for
#   OPENSSL_VERSION      OpenSSL git tag
set -euo pipefail

if [ $# -ne 2 ]; then
  echo "usage: $0 <tdlib/td checkout> <output dir>" >&2
  exit 2
fi

TD_DIR=$(cd "$1" && pwd -P)
mkdir -p "$2"
OUT_DIR=$(cd "$2" && pwd -P)

ABIS=${ABIS:-"arm64-v8a armeabi-v7a x86_64"}
ANDROID_NDK_VERSION=${ANDROID_NDK_VERSION:-28.2.13676358}
ANDROID_API_LEVEL=${ANDROID_API_LEVEL:-21}
OPENSSL_VERSION=${OPENSSL_VERSION:-OpenSSL_1_1_1w}

cd "$TD_DIR/example/android"

# Each upstream step refuses to overwrite its output. A rerun reuses the output
# only if the step finished with the same versions; the stamp is written last,
# so a failed or interrupted step is redone from scratch.
SDK_STAMP="ndk=$ANDROID_NDK_VERSION"
if [ "$(cat SDK/.rn-tdlib-stamp 2>/dev/null)" != "$SDK_STAMP" ]; then
  rm -rf SDK third-party/openssl
  ./fetch-sdk.sh SDK "$ANDROID_NDK_VERSION"
  echo "$SDK_STAMP" > SDK/.rn-tdlib-stamp
fi
OPENSSL_STAMP="ndk=$ANDROID_NDK_VERSION openssl=$OPENSSL_VERSION"
if [ "$(cat third-party/openssl/.rn-tdlib-stamp 2>/dev/null)" != "$OPENSSL_STAMP" ]; then
  rm -rf third-party/openssl
  ./build-openssl.sh SDK "$ANDROID_NDK_VERSION" third-party/openssl "$OPENSSL_VERSION"
  echo "$OPENSSL_STAMP" > third-party/openssl/.rn-tdlib-stamp
fi
./build-tdlib.sh SDK "$ANDROID_NDK_VERSION" third-party/openssl c++_static Java "$ANDROID_API_LEVEL" "$ABIS"

for ABI in $ABIS; do
  mkdir -p "$OUT_DIR/libs/$ABI"
  cp tdlib/libs/"$ABI"/libtdjni.so "$OUT_DIR/libs/$ABI/"
done
mkdir -p "$OUT_DIR/java/org/drinkless/tdlib"
cp tdlib/java/org/drinkless/tdlib/Client.java tdlib/java/org/drinkless/tdlib/TdApi.java "$OUT_DIR/java/org/drinkless/tdlib/"

echo "Android build done: $OUT_DIR"
