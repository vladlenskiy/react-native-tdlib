#!/usr/bin/env bash
# Replaces the shipped TDLib binaries with a build from the "Build TDLib"
# workflow.
#
# usage: install.sh <unpacked artifact dir>
#   or:  install.sh --run <workflow run id>   (downloads the artifact with gh)
#
# The artifact contains android/, ios/ and build-info.json, as assembled by
# .github/workflows/tdlib-build.yml.
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)

if [ "${1:-}" = "--run" ]; then
  [ -n "${2:-}" ] || { echo "usage: $0 --run <run id>" >&2; exit 2; }
  DOWNLOAD=$(mktemp -d)
  trap 'rm -rf "$DOWNLOAD"' EXIT
  # gh picks the repository from the current directory; use this checkout's.
  (cd "$REPO_ROOT" && gh run download "$2" --dir "$DOWNLOAD" --pattern 'tdlib-*')
  # gh puts each artifact in its own directory.
  SRC=$(find "$DOWNLOAD" -mindepth 1 -maxdepth 1 -type d | head -1)
  [ -n "$SRC" ] || { echo "run $2 has no tdlib-* artifact" >&2; exit 1; }
elif [ $# -eq 1 ]; then
  SRC=$(cd "$1" && pwd -P)
else
  echo "usage: $0 <artifact dir> | --run <run id>" >&2
  exit 2
fi

for f in build-info.json android/java/org/drinkless/tdlib/TdApi.java ios/libtdjson.xcframework/Info.plist; do
  [ -e "$SRC/$f" ] || { echo "$SRC/$f is missing; is this a Build TDLib artifact?" >&2; exit 1; }
done

COMMIT=$(sed -nE 's/.*"tdlib_commit": *"([0-9a-f]{40})".*/\1/p' "$SRC/build-info.json")
[ -n "$COMMIT" ] || { echo "$SRC/build-info.json has no tdlib_commit" >&2; exit 1; }

JNI="$REPO_ROOT/android/src/main/jniLibs"
for abi_dir in "$SRC"/android/libs/*/; do
  abi=$(basename "$abi_dir")
  mkdir -p "$JNI/$abi"
  cp "$abi_dir/libtdjni.so" "$JNI/$abi/libtdjni.so"
done
cp "$SRC"/android/java/org/drinkless/tdlib/*.java "$REPO_ROOT/android/src/main/java/org/drinkless/tdlib/"

TDJSON="$REPO_ROOT/ios/Libraries/tdjson"
rm -rf "$TDJSON/libtdjson.xcframework" "$TDJSON/include"
cp -R "$SRC/ios/libtdjson.xcframework" "$TDJSON/"
cp -R "$SRC/ios/include" "$TDJSON/"

cp "$SRC/build-info.json" "$REPO_ROOT/scripts/tdlib/build-info.json"
# Keep the pin on the commit the installed binaries came from, also when the
# workflow ran with a commit input.
echo "$COMMIT" > "$REPO_ROOT/scripts/tdlib/TDLIB_COMMIT"

echo "Installed TDLib $(sed -nE 's/.*"tdlib_version": *"([^"]+)".*/\1/p' "$SRC/build-info.json") ($COMMIT) from $SRC"
echo "Review with: git status && git diff --stat"
