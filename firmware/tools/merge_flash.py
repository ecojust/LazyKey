#!/usr/bin/env python3
"""Create a factory image at flash address 0x0 from the pinned PIO build."""
import hashlib
import os
from pathlib import Path
import subprocess
import sys

project = Path(__file__).resolve().parents[1]
core = Path(os.getenv("PLATFORMIO_CORE_DIR", Path.home() / ".platformio")).expanduser()
build = Path(os.getenv("PLATFORMIO_BUILD_DIR", project / ".pio" / "build")).expanduser() / "esp32dev"
packages = Path(os.getenv("PLATFORMIO_PACKAGES_DIR", core / "packages")).expanduser()
esptool = packages / "tool-esptoolpy" / "esptool.py"
boot_app = packages / "framework-arduinoespressif32" / "tools" / "partitions" / "boot_app0.bin"
images = [(0x1000, build / "bootloader.bin"), (0x8000, build / "partitions.bin"),
          (0xE000, boot_app), (0x10000, build / "firmware.bin")]
for path in [esptool, *(path for _, path in images)]:
    if not path.is_file():
        raise SystemExit(f"Missing {path}; first run pio run -e esp32dev")

# Reject image overlap or an incorrect 4MB board target.
for (address, path), (next_address, _) in zip(images, images[1:] + [(0x400000, Path())]):
    if address + path.stat().st_size > next_address:
        raise SystemExit(f"{path.name} overlaps following partition")

out = project / "dist" / "lazykey-esp32dev.bin"
out.parent.mkdir(exist_ok=True)
cmd = [sys.executable, str(esptool), "--chip", "esp32", "merge_bin",
       "-o", str(out), "--flash_mode", "dio", "--flash_freq", "40m",
       "--flash_size", "4MB"]
for address, path in images:
    cmd.extend([hex(address), str(path)])
subprocess.run(cmd, check=True)
data = out.read_bytes()
if len(data) > 0x400000 or data[0x1000] != 0xE9 or data[0x10000] != 0xE9:
    raise SystemExit("Unexpected ESP32 merged image")
# Bootloader header may be patched by esptool (mode/frequency); the app
# and partition table should be copied intact at their specified addresses.
for address, path in images[1:]:
    if data[address:address + path.stat().st_size] != path.read_bytes():
        raise SystemExit(f"File content mismatch at {address:#x}: {path}")
digest = hashlib.sha256(data).hexdigest()
(out.parent / "SHA256SUMS").write_text(f"{digest}  {out.name}\n", encoding="ascii")
print(f"{out}: {len(data)} bytes, SHA-256 {digest}")
