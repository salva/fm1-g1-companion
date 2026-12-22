#!/usr/bin/env bash
# Linux x86_64. Build one ABI per APK so every supported device has the FFI.
set -euo pipefail
cd "$(dirname "$0")/.."
case ${1:-x86_64} in
    x86_64) abi=x86_64; target=x86_64-linux-android; platform=android-x64 ;;
    arm64-v8a) abi=arm64-v8a; target=aarch64-linux-android; platform=android-arm64 ;;
    *) echo "Uso: bash mobile/build-android.sh [x86_64|arm64-v8a]" >&2; exit 2 ;;
esac
ndk=${ANDROID_NDK_HOME:-${ANDROID_HOME:?Define ANDROID_HOME}/ndk/28.2.13676358}
tools=$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin
cc=$tools/${target}24-clang
if [[ ! -x $cc ]]; then
    echo "Falta el compilador NDK: $cc" >&2
    exit 1
fi

key=${target//-/_}
export "CC_$key=$cc" "AR_$key=$tools/llvm-ar"
export "CARGO_TARGET_${key^^}_LINKER=$cc"
export CARGO_TARGET_DIR="$PWD/target"
cargo build --locked --release --lib --target "$target"
lib=libg1_core.so
install -Dm755 "target/$target/release/$lib" "mobile/android/app/src/main/jniLibs/$abi/$lib"
"$cc" -shared -fPIC -O2 -Wl,-z,defs,-z,max-page-size=16384 native/android.c \
    -L"target/$target/release" -lg1_core \
    -o "mobile/android/app/src/main/jniLibs/$abi/libfm1_render.so"

cd mobile
# --target-platform alone still includes libdartjni.so for other ABIs.
flutter build apk --release --target-platform "$platform" --split-per-abi \
    --dart-define="FM1_G1_LAB=${FM1_G1_LAB:-false}"
apk=build/app/outputs/flutter-apk/app-$abi-release.apk
unzip -tq "$apk" "lib/$abi/$lib" "lib/$abi/libfm1_render.so" "lib/$abi/libflutter.so" "lib/$abi/libapp.so" "lib/$abi/libdartjni.so"
[[ $(unzip -Z1 "$apk" | awk -F/ '$1=="lib" {print $2}' | sort -u) == "$abi" ]]
