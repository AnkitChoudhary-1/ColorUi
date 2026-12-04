#!/system/bin/sh
# Run via `adb shell -T` with the encoded local probe inserted below.
set -eu
test "$(id -u)" = 0
test "$(getenforce)" = Enforcing
umask 077
scratch=$(mktemp -d /data/local/tmp/oneos-binder.XXXXXX)
point="$scratch/binderfs"
cleanup() {
  rm -f "$scratch/probe"
  rmdir "$point" "$scratch"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
mkdir "$point"
base64 -d > "$scratch/probe" <<'ENCODED_BINDER_PROBE'
__BINDER_BINARY__
ENCODED_BINDER_PROBE
sha256sum "$scratch/probe" | { read -r digest filename; test "$digest" = __BINDER_SHA256__; }
chmod 0700 "$scratch/probe"

parent_ns=$(readlink /proc/self/ns/mnt)
framework_pid=$(pidof system_server)
host_binder=$(awk '$5 == "/dev/binderfs" { print }' /proc/self/mountinfo)
test -n "$host_binder"
unshare -m sh -s "$scratch" "$parent_ns" <<'BINDER_PROBE_CHILD'
set -eu
point="$1/binderfs"
test "$(readlink /proc/self/ns/mnt)" != "$2"
mount -t oneos_probe_invalid_type -o private none /data
awk -v path="$point" '
  $5 == path || index(path, $5 "/") == 1 {
    n = length($5)
    if (n > best) { best = n; unsafe = 0 }
    if (n == best) {
      for (i = 7; i <= NF && $i != "-"; i++)
        if ($i ~ /^(shared|master):/) unsafe = 1
    }
  }
  END { if (best < length("/data") || unsafe) exit 1 }
' /proc/self/mountinfo
mount -t binder -o max=8,nosuid,noexec binder "$point"
trap 'umount "$point"' EXIT
awk -v path="$point" '$5 == path { for (i = 7; i < NF; i++) if ($i == "-" && $(i+1) == "binder") ok = 1 } END { exit !ok }' /proc/self/mountinfo
printf '%s\n' 'Private binderfs mount verified.'
"$1/probe" "$point"
umount "$point"
trap - EXIT
BINDER_PROBE_CHILD
test "$(readlink /proc/self/ns/mnt)" = "$parent_ns"
test "$(awk '$5 == "/dev/binderfs" { print }' /proc/self/mountinfo)" = "$host_binder"
test "$(pidof system_server)" = "$framework_pid"
test "$(getprop sys.boot_completed)" = 1
test "$(getenforce)" = Enforcing
cleanup
trap - EXIT
test ! -e "$scratch"
printf 'ColorOS framework PID stayed %s, host Binder mount unchanged, and disposable files removed.\n' "$framework_pid"
