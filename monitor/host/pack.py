#!/usr/bin/env python3
"""Build a 512 KiB image: the shell at address 0, the committed ROM after it."""

import hashlib
import pathlib
import sys

monitor = pathlib.Path(sys.argv[1]).read_bytes()
if len(monitor) != 65536:
    raise SystemExit(f"monitor image is {len(monitor)} bytes")
repo = pathlib.Path(__file__).resolve().parents[2]
base = (repo / "rom" / "sc131.bin").read_bytes()
if len(base) != 524288:
    raise SystemExit(f"rom/sc131.bin is {len(base)} bytes")
image = monitor + base[65536:]
out = pathlib.Path("/data/rom-backups/sc131-yash.bin")
if not out.parent.is_dir():
    out = pathlib.Path("/Users/phillip/Container/ubuntu-data/rom-backups/sc131-yash.bin")
out.write_bytes(image)
print(f"{len(image)} {hashlib.sha256(image).hexdigest()} {out}")
