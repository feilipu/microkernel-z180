#!/usr/bin/env python3
# tools/pack_plan.py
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
"""Pack the 512 KB plan image. This file is the burn image.

Sector 0 is the boot ROM. The payload at 0x1000 copies the kernel and
the shell page, then enters proof_main. ROM services occupy 0x2000.
The kernel image is at 0x0F000. The shell page at 0x10000 is the
linked image: the scheduler and the shell client live in that bank.
The CP/M image is at 0x20000. The CRC covers that span.
"""

import argparse
import pathlib
import sys

SIZE = 512 * 1024
PAYLOAD = 0x1000
CPM_AT = 0x20000
CPM_LEN = 0x0F7E
CPM_SRC = 0xE000
SPAN_END = CPM_AT + CPM_LEN
FL_RESET = bytes.fromhex("afed39f8ed39f9c30000")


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


def load_map(path):
    syms = {}
    for line in path.read_text().splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] == "=":
            raw = parts[2][1:] if parts[2].startswith("$") else parts[2]
            try:
                syms[parts[0]] = int(raw, 16)
            except ValueError:
                pass
    return syms


def need(cond, msg):
    if not cond:
        raise SystemExit(msg)


def place(image, addr, blob):
    end = addr + len(blob)
    need(end <= len(image), f"placement at {addr:#x} exceeds the image")
    image[addr:end] = blob


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--boot", required=True, type=pathlib.Path)
    parser.add_argument("--payload", required=True, type=pathlib.Path)
    parser.add_argument("--payload-map", required=True, type=pathlib.Path)
    parser.add_argument("--product", required=True, type=pathlib.Path)
    parser.add_argument("--product-map", required=True, type=pathlib.Path)
    parser.add_argument("--cpm", required=True, type=pathlib.Path)
    parser.add_argument("--out", required=True, type=pathlib.Path)
    args = parser.parse_args()

    boot = args.boot.read_bytes()
    payload = bytearray(args.payload.read_bytes())
    product = args.product.read_bytes()
    cpm_file = args.cpm.read_bytes()
    pmap = load_map(args.payload_map)
    smap = load_map(args.product_map)

    need(len(boot) <= 0x1000, f"boot ROM is {len(boot)} bytes")
    need(boot[:1] == b"\xC3", "boot ROM does not start with a jump")
    need(boot[0x7B:0x85] == FL_RESET, "fl_reset bytes moved")
    need(payload[:1] == b"\xC3", "payload does not start with a jump")
    need(payload[3:7] == b"SCB1", "payload magic is not SCB1")
    need(len(product) >= 0x10000, "product image is shorter than 64 KB")
    need(product[0x1000:0x1001] == b"\xC3", "product entry at 0x1000 is not a jump")

    proof = smap.get("proof_main")
    shell = smap.get("shell_task")
    shell_end = smap.get("shell_end")
    client = smap.get("sh_client_a")
    client_end = smap.get("sh_client_end")
    common = smap.get("common_code_end")
    fat = smap.get("_cpm_dir_sclust")
    main = smap.get("shell_main")
    go_at = pmap.get("plan_go_at")
    need(proof is not None and 0xF000 <= proof < 0xFF5D, f"proof_main {proof}")
    need(main == 0x1000, f"shell_main {main}")
    need(shell is not None and shell_end is not None and shell < shell_end, "shell range")
    need(shell_end < 0xE000, f"shell_end {shell_end:#x} overlaps the stack")
    need(client is not None and client_end is not None and client < client_end < 0xE000,
         "client range is outside the bank")
    need(common is not None and common <= 0xFF5D, f"common_code_end {common}")
    need(fat is not None and fat >= shell_end,
         f"FAT BSS {fat:#x} overlaps the shell image")
    need(go_at is not None and PAYLOAD < go_at < 0x2000, f"plan_go_at {go_at}")
    need(len(cpm_file) >= CPM_SRC + CPM_LEN, "CP/M file is shorter than the image")

    image = bytearray(b"\xFF" * SIZE)
    place(image, 0, boot)
    place(image, PAYLOAD, payload)
    place(image, 0x2000, product[0x2000:0x10000])
    # The payload copies this whole page into the shell bank. The
    # scheduler is linked after the shell client, so the page is the
    # linked image and not the client span alone.
    place(image, 0x10000, product[:0x10000])
    place(image, CPM_AT, cpm_file[CPM_SRC:CPM_SRC + CPM_LEN])
    image[go_at] = proof & 0xFF
    image[go_at + 1] = (proof >> 8) & 0xFF

    length = SPAN_END - PAYLOAD
    image[0x1007] = length & 0xFF
    image[0x1008] = (length >> 8) & 0xFF
    image[0x1009] = (length >> 16) & 0xFF
    image[0x100A] = 0
    image[0x100B] = 0
    crc = crc16(image[PAYLOAD:SPAN_END])
    image[0x100A] = crc & 0xFF
    image[0x100B] = (crc >> 8) & 0xFF
    check = image[PAYLOAD:SPAN_END]
    zeroed = bytearray(check)
    zeroed[0x0A] = 0
    zeroed[0x0B] = 0
    need(crc16(zeroed) == crc, "CRC did not round-trip")
    need(image[0x0F000:0x10000] == product[0xF000:0x10000], "kernel image mismatch")
    need(image[0x10000:0x20000] == product[:0x10000], "shell page mismatch")
    need(image[0x10000 + shell:0x10000 + shell_end] == product[shell:shell_end],
         "shell image mismatch")
    need(image[CPM_AT:SPAN_END] == cpm_file[CPM_SRC:CPM_SRC + CPM_LEN], "CP/M image mismatch")
    need(image[0x30000:] == b"\xFF" * (SIZE - 0x30000), "free space is not 0xFF")

    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(image)
    print(f"plan {args.out} bytes={SIZE} length={length:#x} crc={crc:#06x}")
    print(f"proof_main={proof:#06x} shell={shell:#06x} shell_end={shell_end:#06x}")
    print(f"client={client:#06x} common={common:#06x} fat={fat:#06x}")
    print("not burned")


if __name__ == "__main__":
    sys.exit(main())
