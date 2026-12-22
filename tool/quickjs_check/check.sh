#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo "usage: $0 [--old <dir>] [--sdk <sdk.js>] [module.js ...]" >&2
  exit 2
}

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
if command -v cygpath > /dev/null; then
  HERE="$(cygpath -m "$HERE")"
  ROOT="$(cygpath -m "$ROOT")"
fi
OLD=""
SDK=""
MODULES=()
while [ $# -gt 0 ]; do
  case "$1" in
    --old) OLD="${2:?}"; shift 2 ;;
    --sdk) SDK="${2:?}"; shift 2 ;;
    -h|--help) usage ;;
    *) MODULES+=("$1"); shift ;;
  esac
done

: "${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}"
NDK="${ANDROID_NDK_HOME:-$ANDROID_HOME/ndk/28.2.13676358}"
CMAKE_BIN="$ANDROID_HOME/cmake/3.22.1/bin"
BIN="$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/bin | head -n 1)"
ADB="$ANDROID_HOME/platform-tools/adb"
PYTHON="$(command -v python3 || command -v python)"
OUT="$HERE/build"
DEVICE_DIR=/data/local/tmp/quickjs_check
# Git Bash on Windows rewrites arguments that look like POSIX paths, device paths included.
export MSYS_NO_PATHCONV=1

rm -rf "$OUT"
mkdir -p "$OUT/new" "$OUT/js"

"$CMAKE_BIN/cmake" -S "$ROOT/android" -B "$OUT/cmake" -G Ninja -DCMAKE_MAKE_PROGRAM="$CMAKE_BIN/ninja" \
  -DCMAKE_TOOLCHAIN_FILE="$NDK/build/cmake/android.toolchain.cmake" \
  -DANDROID_ABI=x86_64 -DANDROID_PLATFORM=android-21 -DCMAKE_BUILD_TYPE=Release > "$OUT/cmake.log"
"$CMAKE_BIN/cmake" --build "$OUT/cmake" >> "$OUT/cmake.log"
"$BIN/llvm-strip" -o "$OUT/new/libfastdev_quickjs_runtime.so" "$OUT/cmake/libfastdev_quickjs_runtime.so"

build_harness() {
  "$BIN/clang" --target=x86_64-linux-android21 -O1 -w -o "$1/harness" "$HERE/harness.c" -I"$2" -L"$1" -lfastdev_quickjs_runtime
}
build_harness "$OUT/new" "$ROOT/android/src/main/c/quickjs"
ENGINES=(new)
if [ -n "$OLD" ]; then
  mkdir -p "$OUT/old"
  cp "$OLD/libfastdev_quickjs_runtime.so" "$OUT/old/"
  build_harness "$OUT/old" "$OLD"
  ENGINES=(old new)
fi

LIB="$OUT/new/libfastdev_quickjs_runtime.so"
echo "== library"
echo "version: $(grep -aoE '20[0-9]{2}-[0-9]{2}-[0-9]{2}' "$LIB" | sort -u | tr '\n' ' ')"
echo "LOAD alignment: $("$BIN/llvm-readelf" -lW "$LIB" | awk '$1 == "LOAD" { print $NF }' | sort -u | tr '\n' ' ')"
tr '\n' ' ' < "$ROOT/lib/quickjs/ffi.dart" | grep -oE "\.lookup<[^']*'[A-Za-z_0-9]+'" | grep -oE "[A-Za-z_0-9]+'$" \
  | tr -d "'" | sort -u > "$OUT/ffi-symbols.txt"
"$BIN/llvm-nm" -D --defined-only "$LIB" | awk '{ print $NF }' | sort -u > "$OUT/exported-symbols.txt"
MISSING="$(comm -23 "$OUT/ffi-symbols.txt" "$OUT/exported-symbols.txt" | tr '\n' ' ')"
echo "FFI symbols: $(comm -12 "$OUT/ffi-symbols.txt" "$OUT/exported-symbols.txt" | wc -l | tr -d ' ') of $(wc -l < "$OUT/ffi-symbols.txt" | tr -d ' ') exported; missing: ${MISSING:-none}"

"$PYTHON" "$HERE/gen_corpus.py" "$OUT/js/corpus.txt"
cp "$HERE/nested_await.js" "$OUT/js/"
STUBS='var console={log(){},info(){},warn(){},error(){},debug(){}};var setTimeout=function(f){Promise.resolve().then(f);return 0};var clearTimeout=function(){};var setInterval=function(){return 0};var clearInterval=function(){};'
MODULE_FILES=()
for m in ${MODULES[@]+"${MODULES[@]}"}; do
  name="$(printf '%s' "$m" | tr '\\' '/' | awk -F/ '{ s = $NF; for (i = NF - 1; i > NF - 4 && i > 0; i--) s = $i "_" s; print s }')"
  cp "$m" "$OUT/js/$name"
  MODULE_FILES+=("$name")
  if [ -n "$SDK" ]; then
    { echo "$STUBS"; cat "$SDK"; echo; cat "$m"; echo; echo 'var result = "loaded";'; } > "$OUT/js/load-$name"
  fi
done

"$ADB" shell rm -rf "$DEVICE_DIR"
"$ADB" shell mkdir -p "$DEVICE_DIR"
for e in "${ENGINES[@]}"; do
  "$ADB" push "$OUT/$e" "$DEVICE_DIR/" > /dev/null
done
"$ADB" push "$OUT/js" "$DEVICE_DIR/" > /dev/null

for e in "${ENGINES[@]}"; do
  echo "== $e engine"
  ARGS="--corpus js/corpus.txt --script js/nested_await.js"
  for name in ${MODULE_FILES[@]+"${MODULE_FILES[@]}"}; do
    ARGS="$ARGS --compile js/$name"
    if [ -n "$SDK" ]; then
      ARGS="$ARGS --script js/load-$name"
    fi
  done
  "$ADB" shell "cd $DEVICE_DIR && chmod 755 $e/harness && LD_LIBRARY_PATH=$e ./$e/harness $ARGS"
done
