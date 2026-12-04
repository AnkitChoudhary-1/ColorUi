from base64 import encodebytes
from hashlib import sha256
from pathlib import Path
import sys

root = Path(__file__).resolve().parent
target = sys.argv[1]
template = "oneos_art_container.sh"
jar = "guest-art.jar"
if target == "k13":
    guard = '\n'.join((
        'test "$(getprop ro.product.model)" = CPH2729',
        'test "$(getprop ro.product.cpu.abi)" = arm64-v8a',
        'test "$(getprop ro.build.display.id)" = "CPH2729_16.0.5.1301(EX01)"',
    ))
    binary = "oneos_art_probe.aarch64"
elif target == "emulator":
    guard = 'test "$(getprop ro.boot.qemu)" = 1'
    binary = "oneos_binder_probe.x86_64"
elif target in ("emulator-service", "emulator-property", "emulator-zygote"):
    guard = 'test "$(getprop ro.boot.qemu)" = 1'
    binary = "oneos_service_probe.x86_64"
    template = "oneos_service_container.sh"
    jar = "guest-service.jar"
else:
    raise SystemExit("Unknown guest probe target")

script = (root / template).read_text().replace("__DEVICE_GUARD__", guard)
files = {"__PROBE": binary, "__JAR": jar}
want_properties = target in ("emulator-property", "emulator-zygote")
if want_properties:
    files["__PROPERTY"] = "oneos_property_probe.x86_64"
want_zygote = target == "emulator-zygote"
if want_zygote:
    files["__ZYGOTEBIN"] = "oneos_zygote_probe.x86_64"
    files["__ZYGOTEJAR"] = "guest-zygote.jar"
script = script.replace("__PROPERTY_MODE__", "yes" if want_properties else "no")
script = script.replace("__ZYGOTE_MODE__", "yes" if want_zygote else "no")
for prefix, path in files.items():
    data = (root / path).read_bytes()
    script = script.replace(prefix + "_DATA__", encodebytes(data).decode().rstrip())
    script = script.replace(prefix + "_SHA__", sha256(data).hexdigest())
print(script, end="")
