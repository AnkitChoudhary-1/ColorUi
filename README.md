# ColorUi

ColorUi is an experiment in running a second Android userspace alongside ColorOS on an OPPO K13 5G (CPH2729). It follows the general approach of [OneOS](https://github.com/fahadalijaved/OneOS): start Android processes in a separate filesystem and give them private Binder and property services while sharing the host kernel. The OneOS project targets supported Samsung devices; this repository contains our own smaller probes for exploring what the OPPO can support.

This is a research prototype. It does not install a ROM, boot a complete guest Android system, or provide a graphical switcher.

| Test | Environment | Result |
| --- | --- | --- |
| Android Runtime (ART), private writable `/data`, private Binder request and reply | OPPO K13 5G, Android 16, temporary root | Passed |
| Java client finds a named service through stock `servicemanager` | Android 16 x86_64 emulator | Passed |
| Stock `getprop` and `setprop` use the guest property service | Android 16 x86_64 emulator | Passed |
| Stock guest Zygote answers its ABI query and forks a child | Android 16 x86_64 emulator | Passed |
| Forked child reaches the Java probe and writes a verified marker | Android 16 x86_64 emulator | Pending |

Start with [the emulator lab guide](docs/emulator.md). The [test results](docs/results.md) record the checkpoints, and [the OPPO K13 notes](docs/oppo-k13.md) explain what this does and does not mean for PixelOS.
