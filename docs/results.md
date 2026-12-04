# Verified results

## OPPO K13 5G ART probe

The Java probe received the expected reply on a disposable Binder device and verified that it could read and write a marker in private `/data`. When the namespace exited, the host framework PID, Binder and `/data` mount records, and Activity Manager check matched expectations. This test did not run a separate Zygote or start a guest Android framework on the phone.

## Android 16 x86_64 emulator

- The stock guest service manager accepted a Java service registration. A second Java process found that service by name and received the expected reply. The emulator's Activity Manager remained visible only on the host Binder instance, and the host could not resolve the guest test service.
- The minimal guest property service provided a separate area. Stock tools read back two successive test values, and the stock guest service manager set `servicemanager.ready=true` in that area. The corresponding host values stayed unchanged.
- The guest stock Zygote answered `x86_64` over its private socket and returned a child PID. With the stock Binder labels applied automatically to the guest devices, the child reached `u:r:shell:s0` and successfully opened the private Binder device. The host's service manager, `system_server`, and Zygote kept their original PIDs and the Activity Manager remained available.
- The child still died during startup before writing the Java marker. A trace observed a crash after Binder opened; the trace alone does not establish its cause. The private log sink could not receive events after the child entered the shell domain, so the next useful checkpoint is obtaining the actual exception or native crash backtrace in the emulator. Success requires matching the marker's PID, parent PID, and UID 2000 to the observed child and guest Zygote.

The emulator kernel did not provide a PID namespace for this test. Mount, network, Binder, and property separation in the probe are narrower than virtual machine isolation.
