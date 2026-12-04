#!/usr/bin/env bash
set -euo pipefail

lab=$(cd -- "$(dirname -- "$0")" && pwd -P)
export ANDROID_HOME="${ONEOS_EMULATOR_SDK:-$lab/android-lab-sdk}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_AVD_HOME="$lab/android-lab-avd"
export ANDROID_USER_HOME="$lab/android-lab-state"
export ANDROID_EMULATOR_HOME="$ANDROID_USER_HOME"
emulator="$ANDROID_HOME/emulator/emulator"
name=OneOS_AOSP_36_headless
avd_dir="$ANDROID_AVD_HOME/$name.avd"
image_rel=system-images/android-36/default/x86_64
log="$lab/oneos-headless-emulator.log"
port=5566
serial="emulator-$port"

test -x "$emulator"
test -r "$ANDROID_HOME/$image_rel/system.img"
if [[ $ANDROID_HOME == "$lab/android-lab-sdk" && ! -d $ANDROID_HOME/platform-tools ]]; then
  adb_dir=$(dirname -- "$(readlink -f -- "$(command -v adb)")")
  ln -s -- "$adb_dir" "$ANDROID_HOME/platform-tools"
fi
if [[ -n $(ss -ltnH 'sport = :5566 or sport = :5567') ]]; then
  printf '%s\n' 'Local emulator ports 5566 and 5567 must be free.' >&2
  exit 1
fi
mkdir -p "$avd_dir" "$ANDROID_USER_HOME"
cat > "$ANDROID_AVD_HOME/$name.ini" <<EOF
avd.ini.encoding=UTF-8
path=$avd_dir
target=android-36
EOF
cat > "$avd_dir/config.ini" <<EOF
AvdId=$name
avd.ini.displayname=$name
avd.ini.encoding=UTF-8
abi.type=x86_64
tag.id=default
tag.display=Android Open Source Project
image.sysdir.1=$image_rel/
disk.dataPartition.size=2G
hw.cpu.arch=x86_64
hw.cpu.ncore=2
hw.gpu.enabled=yes
hw.lcd.density=240
hw.lcd.height=1280
hw.lcd.width=720
hw.ramSize=2048
hw.keyboard=yes
showDeviceFrame=no
EOF

"$emulator" -accel-check
"$emulator" -avd "$name" -port "$port" -accel on -gpu swiftshader -no-window \
  -no-audio -no-snapshot -no-boot-anim -no-metrics > "$log" 2>&1 &
vm=$!
stop_owned_emulator() {
  if kill -0 "$vm" 2>/dev/null; then
    timeout 5s adb -s "$serial" emu kill >/dev/null 2>&1 || kill -TERM "$vm" 2>/dev/null || true
    for ((i=0; i<12; i++)); do
      kill -0 "$vm" 2>/dev/null || break
      sleep 0.5
    done
    kill -0 "$vm" 2>/dev/null && kill -TERM "$vm" 2>/dev/null || true
  fi
  wait "$vm" 2>/dev/null || true
}
trap stop_owned_emulator EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

printf 'Waiting for the local headless AVD (%s).\n' "$serial"
booted=no
for ((i=0; i<65; i++)); do
  if ! kill -0 "$vm" 2>/dev/null; then
    tail -n 40 "$log" >&2
    exit 1
  fi
  if [[ $(timeout 3s adb -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true) == 1 ]]; then
    booted=yes
    break
  fi
  sleep 2
done
if [[ $booted != yes ]]; then
  printf '%s\n' 'Timed out waiting for Android to report a complete boot.' >&2
  tail -n 40 "$log" >&2
  exit 1
fi

timeout 20s adb -s "$serial" shell '
  set -eu
  release=$(getprop ro.build.version.release)
  sdk=$(getprop ro.build.version.sdk)
  abi=$(getprop ro.product.cpu.abi)
  test "$release" = 16
  test "$sdk" = 36
  test "$abi" = x86_64
  test "$(getprop sys.boot_completed)" = 1
  test "$(getprop init.svc.zygote)" = running
  test -d /apex/com.android.art
  test -n "$(pidof system_server)"
  printf "Android %s (API %s, %s) boot completed.\n" "$release" "$sdk" "$abi"
  printf "Zygote: running; system_server PID: %s; ART APEX: mounted.\n" "$(pidof system_server)"
  for svc in activity package; do
    found=$(service check "$svc")
    printf "%s\n" "$found"
    test "$found" = "Service $svc: found"
  done
' | tee "$lab/oneos-headless-emulator.summary"

if (( $# )); then
  "$@" "$serial"
fi
