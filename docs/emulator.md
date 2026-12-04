# Run the emulator lab

Use a Linux x86_64 workstation with KVM, Bash, Python 3, ADB, Clang and LLD, Linux static C toolchains for x86_64 and AArch64 with recent UAPI headers, Java 17 or later, Android SDK platform 35 or newer, and SDK build tools with `d8`. Install the Android Emulator and the **AOSP default** `system-images;android-36;default;x86_64` image; the lab needs an image that permits `adb root`.

The lab uses port `5566` and its own AVD and emulator state under `work/`. `ONEOS_EMULATOR_SDK` is the absolute SDK path. The SDK's `platform-tools` directory should be on `PATH`.

## Build

The property probe links against the emulator's bionic `libc.so` for Android property routines. Copy that library from the disposable emulator; the build does not distribute it. In this example, set `SDK` to the SDK path and `BIONIC_LIBC` to an absolute local destination:

```bash
export ONEOS_EMULATOR_SDK="$SDK"
export PATH="$SDK/platform-tools:$PATH"
export BIONIC_LIBC="$(mktemp)"

bash work/oneos_headless_emulator.sh bash -c '
  set -eu
  test "$1" = emulator-5566
  test "$(adb -s "$1" shell getprop ro.boot.qemu)" = 1
  adb -s "$1" exec-out cat /apex/com.android.runtime/lib64/bionic/libc.so > "$BIONIC_LIBC"
'

ANDROID_JAR="$SDK/platforms/android-35/android.jar" \
D8="$SDK/build-tools/35.0.0/d8" bash work/build.sh
```

If your compiler names differ, set `CC_X86_64` and `CC_AARCH64`. The build puts local probe binaries and DEX archives under `work/`.

## Test the guest

```bash
ONEOS_GUEST_LOGS=1 bash work/oneos_headless_emulator.sh \
  bash "$PWD/work/oneos_run_zygote_emulator.sh"
```

The launcher starts and stops the emulator it owns. The runner checks the emulator serial and boot property, and the guest script also requires UID 0, a completed boot and enforcing SELinux. The guest runs stock binaries in a temporary filesystem with fresh Binder devices, a minimal property server, and private sockets. Stock `/system`, APEX and linker configuration are mounted read-only. The script checks the host's mount records, service visibility and framework PIDs after the guest test, even if the guest fails.

The test currently returns a child PID but can exit nonzero while waiting for Java. Its local output is `work/oneos-zygote.summary`. Set `ONEOS_GUEST_TRACE=1` to collect targeted syscall diagnostics on an emulator with `strace`. The private log sink captures early failures but is still incomplete after the child changes its SELinux domain.
