#!/usr/bin/env python3
# tools/cpm_path.py
#
# Copyright (c) December 2026 Phillip Stevens (feilipu)
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
"""Bind the product shell to the standalone monitor's CP/M field addresses.

emit writes cpm_path.inc from the monitor map before the product link.
check fails the build when the linked product values differ.
"""

import pathlib
import sys

NAMES = (
    "CPM_PATH",
    "hold_sp",
    "bios_alv",
    "bios_dpb",
    "bd_user",
    "bd_drive",
    "bd_dmaa",
)


def load_map(path):
    found = {}
    for line in pathlib.Path(path).read_text().splitlines():
        parts = line.split()
        if len(parts) < 3 or parts[1] != "=" or not parts[2].startswith("$"):
            continue
        if parts[0] not in NAMES:
            continue
        found[parts[0]] = int(parts[2][1:], 16)
    missing = [name for name in NAMES if name not in found]
    if missing:
        raise SystemExit("missing " + ", ".join(missing))
    return found


def emit(monitor_map, dest):
    found = load_map(monitor_map)
    text = "".join("defc %s = %#06x\n" % (name, found[name]) for name in NAMES)
    pathlib.Path(dest).write_text(text)


def load_present(path):
    found = {}
    for line in pathlib.Path(path).read_text().splitlines():
        parts = line.split()
        if len(parts) < 3 or parts[1] != "=" or not parts[2].startswith("$"):
            continue
        if parts[0] not in NAMES:
            continue
        found[parts[0]] = int(parts[2][1:], 16)
    return found


def check(monitor_map, product_map):
    monitor = load_map(monitor_map)
    product = load_present(product_map)
    required = ("CPM_PATH", "bios_alv", "bios_dpb")
    missing = [name for name in required if name not in product]
    if missing:
        raise SystemExit("product map is missing " + ", ".join(missing))
    for name, value in product.items():
        if monitor[name] != value:
            raise SystemExit(
                "%s monitor %#06x product %#06x" % (name, monitor[name], value)
            )
    print("cpm path matches " + ", ".join(sorted(product)))


def main():
    if len(sys.argv) == 4 and sys.argv[1] == "emit":
        emit(sys.argv[2], sys.argv[3])
        return
    if len(sys.argv) == 4 and sys.argv[1] == "check":
        check(sys.argv[2], sys.argv[3])
        return
    raise SystemExit("usage: cpm_path.py emit monitor.map cpm_path.inc | check monitor.map product.map")


if __name__ == "__main__":
    main()
