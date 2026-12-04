#!/system/bin/sh
set -eu
__DEVICE_GUARD__
test "$(getprop sys.boot_completed)" = 1
test "$(id -u)" = 0
test "$(getenforce)" = Enforcing
ulimit -c 0
umask 077
scratch=$(mktemp -d /data/local/tmp/oneos-binder.XXXXXX)
point="$scratch/binderfs"
root="$scratch/root"
cleanup() {
  rm -f "$scratch/probe" "$scratch/guest-art.jar"
  rmdir "$point" "$root" "$scratch"
}
trap cleanup EXIT
mkdir "$point" "$root"
base64 -d > "$scratch/probe" <<'TEST_BINARY'
__PROBE_DATA__
TEST_BINARY
base64 -d > "$scratch/guest-art.jar" <<'TEST_JAR'
__JAR_DATA__
TEST_JAR
sha256sum "$scratch/probe" | { read -r digest rest; test "$digest" = __PROBE_SHA__; }
sha256sum "$scratch/guest-art.jar" | { read -r digest rest; test "$digest" = __JAR_SHA__; }
chmod 0700 "$scratch/probe"
parent_ns=$(readlink /proc/self/ns/mnt)
framework_pid=$(pidof system_server)
host_binder=$(awk '$5 == "/dev/binderfs" { print }' /proc/self/mountinfo)
host_data=$(awk '$5 == "/data" { print }' /proc/self/mountinfo)
test -n "$host_binder"
test -n "$host_data"
unshare -m sh -s "$scratch" "$parent_ns" <<'ART_CHILD'
set -eu
scratch=$1
point="$scratch/binderfs"
root="$scratch/root"
test "$(readlink /proc/self/ns/mnt)" != "$2"
mount -t oneos_probe_invalid_type -o private none /data
awk -v path="$root" '
  $5 == path || index(path, $5 "/") == 1 {
    n = length($5)
    if (n > best) { best = n; unsafe = 0 }
    if (n == best) for (i = 7; i <= NF && $i != "-"; i++)
      if ($i ~ /^(shared|master):/) unsafe = 1
  }
  END { if (best < length("/data") || unsafe) exit 1 }
' /proc/self/mountinfo
mount -t tmpfs -o size=128m,nosuid,mode=0755 tmpfs "$root"
mkdir -m 0755 "$root/system" "$root/system_ext" "$root/apex" "$root/linkerconfig" "$root/proc" "$root/data" "$root/dev"
mkdir -m 0755 "$root/dev/__properties__" "$root/dev/socket" "$root/data/dalvik-cache"
for device in null zero random urandom binder hwbinder; do : > "$root/dev/$device"; done
mount -t proc -o ro,nosuid,nodev,noexec proc "$root/proc"
"$scratch/probe" --stage-runtime "$root"
printf G > "$root/data/guest-marker"
cp "$scratch/guest-art.jar" "$root/data/guest-art.jar"
chmod 0444 "$root/data/guest-art.jar"
mount -t binder -o max=8,nosuid,noexec binder "$point"
awk -v path="$point" '$5 == path { for (i = 7; i < NF; i++) if ($i == "-" && $(i+1) == "binder") ok = 1 } END { exit !ok }' /proc/self/mountinfo
printf '%s\n' 'Guest filesystem and disposable binderfs mounted in the child namespace.'
"$scratch/probe" "$point" "$root"
test "$(cat "$root/data/guest-written")" = art-and-binder
printf '%s\n' 'Guest write verified before the namespace exited.'
ART_CHILD
test "$(readlink /proc/self/ns/mnt)" = "$parent_ns"
test "$(awk '$5 == "/dev/binderfs" { print }' /proc/self/mountinfo)" = "$host_binder"
test "$(awk '$5 == "/data" { print }' /proc/self/mountinfo)" = "$host_data"
test "$(pidof system_server)" = "$framework_pid"
test "$(getenforce)" = Enforcing
test ! -e "$root/data/guest-written"
test ! -e "$point/binder-control"
service check activity | grep -Fx 'Service activity: found'
cleanup
trap - EXIT
test ! -e "$scratch"
printf 'Host framework PID stayed %s; host Binder and /data mounts were unchanged and the guest files were removed.\n' "$framework_pid"
