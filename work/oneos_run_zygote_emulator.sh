#!/usr/bin/env bash
set -euo pipefail
serial=${1:?Specify emulator serial}
test "$serial" = emulator-5566
test "$(timeout 8s adb -s "$serial" shell getprop ro.boot.qemu | tr -d '\r')" = 1
timeout 10s adb -s "$serial" root
timeout 15s adb -s "$serial" wait-for-device
lab=$(cd -- "$(dirname -- "$0")" && pwd -P)
logs=${ONEOS_GUEST_LOGS:-0}
trace=${ONEOS_GUEST_TRACE:-0}
case "$logs" in 0|1) ;; *) exit 2 ;; esac
case "$trace" in 0|1) ;; *) exit 2 ;; esac
python3 "$lab/oneos_stage_art.py" emulator-zygote | timeout 65s adb -s "$serial" shell -T "ONEOS_GUEST_LOGS=$logs ONEOS_GUEST_TRACE=$trace sh -s" 2>&1 | tee "$lab/oneos-zygote.summary"
