#!/usr/bin/env python3
# tools/pack_product.py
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
"""Pack the 512 KB socket image. This file is not burned.

Sector 0 is the boot ROM. The payload header is at 0x1000. The kernel
image is at 0x0F000. The shell bank occupies 0x10000 and its code is
at 0x11000. The CP/M marker is at 0x20000. The CRC covers 0x1000
through that marker.
"""

import argparse
import pathlib
import sys

SIZE = 512 * 1024
PAYLOAD = 0x1000
KERNEL = 0x0F000
SHELL = 0x11000
CPM = 0x20000
SPAN_END = CPM + 4


def crc16(data, init=0xFFFF):
    crc = init & 0xFFFF
    for byte in data:
        crc ^= (byte & 0xFF) << 8
        for _ in range(8):
            if crc & 0x8000:
                crc = ((crc << 1) ^ 0x1021) & 0xFFFF
            else:
                crc = (crc << 1) & 0xFFFF
    return crc


def place(image, addr, blob):
    end = addr + len(blob)
    if end > len(image):
        raise SystemExit(f"placement at {addr:#x} exceeds the image")
    image[addr:end] = blob


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot", required=True, type=pathlib.Path)
    parser.add_argument("--payload", required=True, type=pathlib.Path)
    parser.add_argument("--kernel", required=True, type=pathlib.Path)
    parser.add_argument("--shell", required=True, type=pathlib.Path)
    parser.add_argument("--out", required=True, type=pathlib.Path)
    args = parser.parse_args()

    boot = args.boot.read_bytes()
    payload = args.payload.read_bytes()
    kernel = args.kernel.read_bytes()
    shell = args.shell.read_bytes()
    if len(boot) > 0x1000:
        raise SystemExit(f"boot ROM is {len(boot)} bytes")
    if payload[:1] != b"\xC3" or payload[3:7] != b"SCB1":
        raise SystemExit("payload header is not C3 / SCB1")
    image = bytearray(b"\xFF" * SIZE)
    place(image, 0, boot)
    place(image, PAYLOAD, payload)
    place(image, KERNEL, kernel)
    place(image, SHELL, shell)
    image[CPM:CPM + 4] = b"CPM1"
    length = SPAN_END - PAYLOAD
    image[0x1007] = length & 0xFF
    image[0x1008] = (length >> 8) & 0xFF
    image[0x1009] = (length >> 16) & 0xFF
    image[0x100A] = 0
    image[0x100B] = 0
    crc = crc16(image[PAYLOAD:SPAN_END])
    image[0x100A] = crc & 0xFF
    image[0x100B] = (crc >> 8) & 0xFF
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(image)
    print(f"socket {args.out} bytes={SIZE} length={length:#x} crc={crc:#06x}")
    print("not burned")


if __name__ == "__main__":
    sys.exit(main())
