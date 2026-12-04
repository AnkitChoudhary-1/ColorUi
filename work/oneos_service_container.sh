#!/system/bin/sh
set -eu
test "$(getprop ro.boot.qemu)" = 1
test "$(getprop sys.boot_completed)" = 1
test "$(id -u)" = 0
test "$(getenforce)" = Enforcing
ulimit -c 0
umask 077
scratch=$(mktemp -d /data/local/tmp/oneos-binder.XXXXXX)
point="$scratch/binderfs"
root="$scratch/root"
property_mode=__PROPERTY_MODE__
zygote_mode=__ZYGOTE_MODE__
cleanup() {
  rm -f "$scratch/probe" "$scratch/guest-service.jar" "$scratch/property-probe" "$scratch/zygote-probe" "$scratch/guest-zygote.jar"
  rmdir "$point" "$root" "$scratch"
}
trap cleanup EXIT
mkdir "$point" "$root"
base64 -d > "$scratch/probe" <<'TEST_BINARY'
__PROBE_DATA__
TEST_BINARY
base64 -d > "$scratch/guest-service.jar" <<'TEST_JAR'
__JAR_DATA__
TEST_JAR
sha256sum "$scratch/probe" | { read -r digest rest; test "$digest" = __PROBE_SHA__; }
sha256sum "$scratch/guest-service.jar" | { read -r digest rest; test "$digest" = __JAR_SHA__; }
chmod 0700 "$scratch/probe"
if [ "$property_mode" = yes ]; then
  base64 -d > "$scratch/property-probe" <<'TEST_PROPERTY_BINARY'
__PROPERTY_DATA__
TEST_PROPERTY_BINARY
  sha256sum "$scratch/property-probe" | { read -r digest rest; test "$digest" = __PROPERTY_SHA__; }
fi
if [ "$zygote_mode" = yes ]; then
  base64 -d > "$scratch/zygote-probe" <<'TEST_ZYGOTE_BINARY'
__ZYGOTEBIN_DATA__
TEST_ZYGOTE_BINARY
  base64 -d > "$scratch/guest-zygote.jar" <<'TEST_ZYGOTE_JAR'
__ZYGOTEJAR_DATA__
TEST_ZYGOTE_JAR
  sha256sum "$scratch/zygote-probe" | { read -r digest rest; test "$digest" = __ZYGOTEBIN_SHA__; }
  sha256sum "$scratch/guest-zygote.jar" | { read -r digest rest; test "$digest" = __ZYGOTEJAR_SHA__; }
  chmod 0700 "$scratch/zygote-probe"
fi
parent_ns=$(readlink /proc/self/ns/mnt)
parent_net=$(readlink /proc/self/ns/net)
framework_pid=$(pidof system_server)
host_sm=$(pidof servicemanager)
host_zygote=$(pidof zygote64)
host_binder=$(awk '$5 == "/dev/binderfs" { print }' /proc/self/mountinfo)
host_data=$(awk '$5 == "/data" { print }' /proc/self/mountinfo)
host_selinux=$(awk '$5 == "/sys/fs/selinux" || index($5, "/sys/fs/selinux/") == 1 { print }' /proc/self/mountinfo)
host_probe=$(getprop debug.oneos.probe)
host_readiness=$(getprop servicemanager.ready)
test -n "$host_binder"
test -n "$host_data"
test -n "$host_selinux"
test -x /system/bin/servicemanager
set -- -m
if [ "$zygote_mode" = yes ]; then set -- -m -n; fi
guest_status=0
unshare "$@" sh -s "$scratch" "$parent_ns" "$property_mode" "$zygote_mode" "$parent_net" <<'SERVICE_CHILD' || guest_status=$?
set -eu
scratch=$1
point="$scratch/binderfs"
root="$scratch/root"
property_mode=$3
zygote_mode=$4
guest_cgroup=
cleanup_guest_cgroup() {
  if [ -n "$guest_cgroup" ]; then
    case "$guest_cgroup" in /sys/fs/cgroup/oneos-zygote.*) ;; *) return 1 ;; esac
    if grep -Fxq 'populated 1' "$guest_cgroup/cgroup.events"; then
      printf '1\n' > "$guest_cgroup/cgroup.kill"
      for try in 1 2 3 4 5 6 7 8; do
        grep -Fxq 'populated 1' "$guest_cgroup/cgroup.events" || break
        sleep 0.1
      done
    fi
    find "$guest_cgroup" -depth -type d -exec rmdir {} \;
    test ! -e "$guest_cgroup"
  fi
}
trap cleanup_guest_cgroup EXIT
test "$(readlink /proc/self/ns/mnt)" != "$2"
if [ "$zygote_mode" = yes ]; then test "$(readlink /proc/self/ns/net)" != "$5"; fi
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
mkdir -m 0755 "$root/sys" "$root/sys/fs"
mkdir -p -m 0755 "$root/dev/__properties__" "$root/dev/socket" "$root/data/dalvik-cache" "$root/sys/fs/selinux"
for device in null zero random urandom binder hwbinder; do : > "$root/dev/$device"; done
if [ "$zygote_mode" = yes ]; then
  mount -t proc -o nosuid,nodev,noexec proc "$root/proc"
  mkdir -p -m 0755 "$root/vendor/etc/selinux" "$root/product/etc/selinux" "$root/storage" "$root/data/probe-output" "$root/sys/fs/cgroup"
  ln -s /system/etc "$root/etc"
  test "$(stat -f -c '%t' /sys/fs/cgroup)" = 63677270
  guest_cgroup=$(mktemp -d /sys/fs/cgroup/oneos-zygote.XXXXXX)
  mkdir "$guest_cgroup/launcher" "$guest_cgroup/system" "$guest_cgroup/apps"
  if grep -wq memory "$guest_cgroup/cgroup.controllers"; then
    printf '+memory\n' > "$guest_cgroup/cgroup.subtree_control"
    printf '+memory\n' > "$guest_cgroup/system/cgroup.subtree_control"
    printf '+memory\n' > "$guest_cgroup/apps/cgroup.subtree_control"
  fi
  mount -o bind "$guest_cgroup" "$root/sys/fs/cgroup"
  mount -t oneos_probe_invalid_type -o private none "$root/sys/fs/cgroup"
  test "$(stat -f -c '%t' "$root/sys/fs/cgroup")" = 63677270
  chown 2000:2000 "$root/data/probe-output"
  printf Z > "$root/data/probe-output/marker"
  chown 2000:2000 "$root/data/probe-output/marker"
  chcon u:object_r:shell_data_file:s0 "$root/data/probe-output" "$root/data/probe-output/marker"
  printf Z > "$root/data/oneos-zygote-marker"
  cp "$scratch/guest-zygote.jar" "$root/data/guest-zygote.jar"
  chmod 0444 "$root/data/guest-zygote.jar" "$root/data/oneos-zygote-marker"
else
  mount -t proc -o ro,nosuid,nodev,noexec proc "$root/proc"
fi
if [ "$property_mode" = yes ]; then
  stage=--stage-private-properties
  if [ "$zygote_mode" = yes ]; then stage=--stage-zygote; fi
  "$scratch/probe" "$stage" "$root"
  cp /dev/__properties__/property_info "$root/dev/__properties__/property_info"
  chmod 0444 "$root/dev/__properties__/property_info"
  cp "$scratch/property-probe" "$root/data/property-probe"
  chmod 0700 "$root/data/property-probe"
else
  "$scratch/probe" --stage-service-manager "$root"
fi
test "$(chroot "$root" /system/bin/getenforce)" = Enforcing
cp "$scratch/guest-service.jar" "$root/data/guest-service.jar"
chmod 0444 "$root/data/guest-service.jar"
mount -t binder -o max=8,nosuid,noexec binder "$point"
allocate=--allocate-only
# Android's existing SELinux policy labels the standard names inside binderfs.
if [ "$zygote_mode" = yes ]; then allocate=--allocate-stock-devices; fi
"$scratch/probe" "$point" "$root" "$allocate"
if [ "$zygote_mode" = yes ]; then
  for device in binder hwbinder; do
    test "$(stat -L -c '%t:%T' "/dev/$device")" != "$(stat -c '%t:%T' "$root/dev/$device")"
    ls -Zd "$root/dev/$device" | grep -Fq "u:object_r:${device}_device:s0 "
  done
  chown 0:2000 "$root/dev/binder" "$root/dev/hwbinder"
  chmod 0660 "$root/dev/binder" "$root/dev/hwbinder"
  printf '%s\n' 'Private Binder devices use the stock labels and different device numbers from the host.'
fi
test -c "$root/dev/binder"
test -c "$root/dev/hwbinder"
export CLASSPATH=/data/guest-service.jar ANDROID_DATA=/data

sm_pid=
server_pid=
prop_pid=
zygote_pid=
guest_log_pid=
trace_pid=
stop_guest() {
  if [ -n "$trace_pid" ]; then kill -INT "$trace_pid" 2>/dev/null || true; wait "$trace_pid" 2>/dev/null || true; fi
  if [ -n "$zygote_pid" ]; then kill -TERM "$zygote_pid" 2>/dev/null || true; wait "$zygote_pid" 2>/dev/null || true; fi
  if [ -n "$server_pid" ]; then kill -TERM "$server_pid" 2>/dev/null || true; wait "$server_pid" 2>/dev/null || true; fi
  if [ -n "$sm_pid" ]; then kill -TERM "$sm_pid" 2>/dev/null || true; wait "$sm_pid" 2>/dev/null || true; fi
  if [ -n "$prop_pid" ]; then kill -TERM "$prop_pid" 2>/dev/null || true; wait "$prop_pid" 2>/dev/null || true; fi
  if [ -n "$guest_log_pid" ]; then kill -TERM "$guest_log_pid" 2>/dev/null || true; wait "$guest_log_pid" 2>/dev/null || true; fi
  for log in "$root/data/sm.log" "$root/data/server.log" "$root/data/property.log" "$root/data/zygote.log"; do
    if [ -f "$log" ]; then cat "$log"; fi
  done
  if [ -f "$root/data/zygote-android.log" ]; then
    grep -Ei 'fatal|abort message|check failed|exception|EACCES|denied|Unsupported.*socket|socket.*allowlist|libprocessgroup|Failed to make|selinux|seapp' "$root/data/zygote-android.log" | tail -n 36 || true
    tail -n 35 "$root/data/zygote-android.log"
  fi
  if [ -n "$guest_cgroup" ]; then
    umount "$root/sys/fs/cgroup"
    cleanup_guest_cgroup
  fi
}
trap stop_guest EXIT
trap 'exit 130' INT
trap 'exit 143' HUP TERM
if [ "$property_mode" = yes ]; then
  live_host_probe=$(getprop debug.oneos.probe)
  live_host_readiness=$(getprop servicemanager.ready)
  # Bionic creates stock property files in mode 0444. Keep these readable after the UID drop.
  (umask 022; exec chroot "$root" /data/property-probe) > "$root/data/property.log" 2>&1 &
  prop_pid=$!
  tries=0
  until [ -S "$root/dev/socket/property_service" ]; do
    kill -0 "$prop_pid" 2>/dev/null || { printf '%s\n' 'Guest property test service exited.' >&2; exit 1; }
    tries=$((tries+1))
    test "$tries" -lt 24
    sleep 0.25
  done
  test "$(chroot "$root" /system/bin/getprop servicemanager.ready)" = false
  for value in private-first private-second; do
    timeout 4s chroot "$root" /system/bin/setprop debug.oneos.probe "$value"
    test "$(chroot "$root" /system/bin/getprop debug.oneos.probe)" = "$value"
    test "$(getprop debug.oneos.probe)" = "$live_host_probe"
  done
  printf '%s\n' 'Stock setprop/getprop verified two guest values; the live host value did not change.'
fi
chroot "$root" /system/bin/servicemanager /dev/binder > "$root/data/sm.log" 2>&1 &
sm_pid=$!
tries=0
until timeout 1s chroot "$root" /system/bin/service check manager 2>/dev/null | grep -Fxq 'Service manager: found'; do
  kill -0 "$sm_pid" 2>/dev/null || { printf '%s\n' 'Guest stock service manager exited.' >&2; exit 1; }
  tries=$((tries+1))
  test "$tries" -lt 8 || { printf '%s\n' 'Guest service manager did not become ready.' >&2; exit 1; }
  sleep 0.25
done
printf 'Guest stock servicemanager is PID %s.\n' "$sm_pid"
if [ "$property_mode" = yes ]; then
  test "$(chroot "$root" /system/bin/getprop servicemanager.ready)" = true
  test "$(getprop servicemanager.ready)" = "$live_host_readiness"
  printf '%s\n' 'Guest stock servicemanager published servicemanager.ready=true privately.'
  if [ "$zygote_mode" = yes ]; then
    if [ "${ONEOS_GUEST_LOGS:-0}" = 1 ]; then
      "$scratch/zygote-probe" logs "$root" > "$root/data/zygote-android.log" 2>&1 &
      guest_log_pid=$!
      tries=0
      until [ -S "$root/dev/socket/logdw" ]; do
        kill -0 "$guest_log_pid" 2>/dev/null || exit 1
        tries=$((tries+1))
        test "$tries" -lt 15
        sleep 0.1
      done
    fi
    (printf '0\n' > "$guest_cgroup/launcher/cgroup.procs"; exec "$scratch/zygote-probe" launch "$root") < /dev/null > "$root/data/zygote.log" 2>&1 &
    zygote_pid=$!
    tries=0
    until reply=$(timeout 2s "$scratch/zygote-probe" query "$root" 2>/dev/null); do
      kill -0 "$zygote_pid" 2>/dev/null || { printf '%s\n' 'Guest Zygote exited.' >&2; exit 1; }
      tries=$((tries+1))
      test "$tries" -lt 10 || { printf '%s\n' 'Guest Zygote did not answer the ABI query.' >&2; exit 1; }
      sleep 0.25
    done
    printf '%s\n' "$reply"
    if [ "${ONEOS_GUEST_LOGS:-0}" = 1 ]; then ls -l "/proc/$zygote_pid/fd"; cat /proc/net/unix; fi
    if [ "${ONEOS_GUEST_TRACE:-0}" = 1 ]; then
      strace -f -y -s 240 -e trace=openat,write,read,setuid,setgid,prctl,connect,sendto,sendmsg,exit_group -o "$root/data/zygote.trace" -p "$zygote_pid" 2> "$root/data/trace.log" &
      trace_pid=$!
      for try in 1 2 3 4 5 6 7 8 9 10; do
        grep -q 'attached' "$root/data/trace.log" && break
        sleep 0.1
      done
    fi
    child_pid=$(timeout 8s "$scratch/zygote-probe" fork-test "$root")
    printf 'Guest Zygote PID %s returned child PID %s.\n' "$zygote_pid" "$child_pid"
    tries=0
    until [ -s "$root/data/probe-output/child" ]; do
      tries=$((tries+1))
      test "$tries" -lt 25 || {
        printf '%s\n' 'Forked child did not write its guest marker.' >&2
        if [ -d "/proc/$child_pid" ]; then
          ps -p "$child_pid" -o PID,PPID,UID,LABEL,STAT,WCHAN,NAME || true
          cat "/proc/$child_pid/wchan" 2>/dev/null || true
        fi
        if [ -n "$trace_pid" ]; then
          cat "$root/data/trace.log"
          awk -v pid="$child_pid" '$1 == pid && /attr\/current|selinux|probe-output|guest-zygote|EACCES|EPERM|SIG|logdw|exit_group/ { print }' "$root/data/zygote.trace" | tail -n 45
          awk -v pid="$child_pid" '$1 == pid { print }' "$root/data/zygote.trace" | tail -n 35
        fi
        exit 1
      }
      sleep 0.25
    done
    test "$(cat "$root/data/probe-output/child")" = "$child_pid:$zygote_pid:2000"
    printf '%s\n' 'Forked Java child verified its guest filesystem, parent PID, and UID 2000.'
  fi
else
chroot "$root" /system/bin/app_process /system/bin oneos.ServiceProbe server > "$root/data/server.log" 2>&1 &
server_pid=$!
tries=0
until [ -f "$root/data/server-ready" ]; do
  kill -0 "$server_pid" 2>/dev/null || { printf '%s\n' 'Guest Java server exited.' >&2; exit 1; }
  tries=$((tries+1))
  test "$tries" -lt 40
  sleep 0.25
done
printf 'Guest Java server PID is %s.\n' "$server_pid"
timeout 12s chroot "$root" /system/bin/app_process /system/bin oneos.ServiceProbe client
fi
stop_guest
trap - EXIT
SERVICE_CHILD
test "$(readlink /proc/self/ns/mnt)" = "$parent_ns"
test "$(awk '$5 == "/dev/binderfs" { print }' /proc/self/mountinfo)" = "$host_binder"
test "$(awk '$5 == "/data" { print }' /proc/self/mountinfo)" = "$host_data"
test "$(awk '$5 == "/sys/fs/selinux" || index($5, "/sys/fs/selinux/") == 1 { print }' /proc/self/mountinfo)" = "$host_selinux"
test "$(pidof system_server)" = "$framework_pid"
test "$(pidof servicemanager)" = "$host_sm"
test "$(pidof zygote64)" = "$host_zygote"
test "$(getenforce)" = Enforcing
test "$(getprop debug.oneos.probe)" = "$host_probe"
test "$(getprop servicemanager.ready)" = "$host_readiness"
service check activity | grep -Fx 'Service activity: found'
service check oneos.probe | grep -Fx 'Service oneos.probe: not found'
test ! -e "$point/binder-control"
cleanup
trap - EXIT
test ! -e "$scratch"
printf 'Host servicemanager, system_server, and Zygote stayed running with the same PIDs; guest files were removed.\n'
exit "$guest_status"
