# OPPO K13 5G

The device used in the initial test was an OPPO K13 5G (`CPH2729`), ARM64, build `CPH2729_16.0.5.1301(EX01)`, with Android 16, a locked bootloader, and root already available over ADB until reboot. The ART test used a disposable writable guest filesystem and private Binder; it used the existing `/system_ext` read-only for an OPPO runtime dependency. ColorOS's `system_server` PID, Binder mount, and `/data` mount stayed unchanged during the test. SELinux reported `Enforcing`.

The Zygote test is for the Android emulator only. A successful fork or guest Java program does not establish that a complete second Android can run on the K13. The guest still needs its own framework services, and graphics, input, storage, and hardware need separate compatibility work.

## PixelOS and flashing

Temporary root is access inside the running OS. It does not unlock the bootloader or replace the OS that the phone starts after reboot. Flashing PixelOS Android 17 needs a supported unlock method for the exact model and region and a compatible PixelOS build with installation instructions. The [official download page](https://pixelos.net/download) and [Android 17 device list](https://github.com/PixelOS-AOSP/official_devices/tree/seventeen/API/devices) did not list the OPPO K13 5G (`CPH2729` / `OP5EE3L1`) when checked. There is no verified installation path or reliable ETA from this project. An image for another device is not a substitute.
