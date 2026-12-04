#!/usr/bin/env bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
: "${ANDROID_JAR:?Set ANDROID_JAR to an Android SDK platform android.jar}"
: "${D8:?Set D8 to the Android SDK build-tools d8 executable}"
: "${BIONIC_LIBC:?Set BIONIC_LIBC to libc.so from the x86_64 Android emulator}"
x86_cc=${CC_X86_64:-x86_64-linux-gnu-gcc}
arm_cc=${CC_AARCH64:-aarch64-linux-gnu-gcc}
clang_cc=${CLANG:-clang}
java_cc=${JAVAC:-javac}
scratch=$(mktemp -d "$PWD/.build.XXXXXX")
trap 'rm -rf -- "$scratch"' EXIT

for compiler in "$x86_cc" "$arm_cc" "$clang_cc" "$java_cc" "$D8"; do
  command -v "$compiler" >/dev/null
done
test -r "$ANDROID_JAR"
test -r "$BIONIC_LIBC"
readelf -h "$BIONIC_LIBC" | grep -Eq 'Machine:.*X86-64'

"$x86_cc" -static -O2 -Wall -Wextra -Werror -s -o "$scratch/oneos_binder_probe.x86_64" oneos_binder_probe.c
cp "$scratch/oneos_binder_probe.x86_64" "$scratch/oneos_service_probe.x86_64"
"$arm_cc" -static -O2 -Wall -Wextra -Werror -s -o "$scratch/oneos_binder_probe.aarch64" oneos_binder_probe.c
cp "$scratch/oneos_binder_probe.aarch64" "$scratch/oneos_art_probe.aarch64"
"$x86_cc" -D_GNU_SOURCE -static -O2 -Wall -Wextra -Werror -s -o "$scratch/oneos_zygote_probe.x86_64" oneos_zygote_probe.c
"$arm_cc" -ffreestanding -fno-stack-protector -nostdlib -static -Os -s -Wl,-e,_start -o "$scratch/oneos_guest_probe.aarch64" oneos_guest_probe.c
"$clang_cc" --target=x86_64-linux-android35 -fuse-ld=lld -fPIE -pie -ffreestanding -fno-stack-protector -nostdlib \
  -Os -Wall -Wextra -Werror -Wl,-e,_start,--dynamic-linker=/system/bin/linker64 -o "$scratch/oneos_property_probe.x86_64" \
  oneos_property_probe.c "$BIONIC_LIBC"

for name in Art Service Zygote; do
  classes="$scratch/$name"
  mkdir "$classes"
  "$java_cc" --release 8 -classpath "$ANDROID_JAR" -d "$classes" "${name}Probe.java"
  "$D8" --min-api 35 --lib "$ANDROID_JAR" --output "$scratch/guest-${name,,}.jar" "$classes"/oneos/*.class
done
mv -- "$scratch"/*.x86_64 "$scratch"/*.aarch64 "$scratch"/*.jar .
printf '%s\n' 'Built the Android guest probes.'
