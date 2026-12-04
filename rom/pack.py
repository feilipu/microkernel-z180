#!/usr/bin/env python3
# rom/pack.py
#
# Copyright (c) November 2026 Phillip Stevens (feilipu)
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
#
"""Pack the 512 KB SC131 ROM from the landed images.

The reset slot is build/images/boot-smoke/smoke.bin, unmodified, because reset
fetches physical 0. The loader, the src/kernel + src/cpm + src/disk system image, and
the loader's application payload occupy the next 64 KB slots. Empty
slots and the tail of a short image are 0xFF, the erased SST39SF040
state. Gaps inside a landed image stay the 0x00 bytes section_image.py
already wrote. The last slot is a directory of those regions. Nothing
else is written.
"""

import argparse
import hashlib
import pathlib
import struct
import sys

ROM_SIZE = 0x80000
SLOT = 0x10000
DIR_OFFSET = 0x70000
DIR_SPAN = 0x10000
PAD = 0xFF
HEADER_BYTES = 64
RECORD_BYTES = 48
MAGIC = b"SC131ROM"
VERSION = 1
KIND_SPAN = 1
KIND_SLICE = 2

SOURCES = {
    "reset": "build/images/boot-smoke/smoke.bin",
    "loader": "build/images/boot-loader/loader.bin",
    "system": "build/images/system/system.bin",
    "app0": "build/images/boot-loader/loader.bin app_image",
    "app1": "erased 0xFF",
    "app2": "erased 0xFF",
    "pad": "erased 0xFF",
    "ldsys": "build/images/boot-loader/loader.bin sys_image",
    "ldapp": "build/images/boot-loader/loader.bin app_image",
    "hole": "section_image zero fill",
    "copier": "build/images/boot-loader/loader.bin loader_main",
}


def sum16(data):
    """16-bit byte sum. The same width as src/boot/loader.asm checksum."""
    return sum(data) & 0xFFFF


def sum32(data):
    return sum(data) & 0xFFFFFFFF


def hex_width(value, width):
    return f"0x{value:0{width}X}"


def load_symbols(path):
    symbols = {}
    for line in path.read_text().splitlines():
        if "=" not in line:
            continue
        left, right = line.split("=", 1)
        raw = right.strip().split()[0] if right.strip() else ""
        if not raw.startswith("$"):
            continue
        try:
            symbols[left.strip()] = int(raw[1:], 16)
        except ValueError:
            continue
    return symbols


def need(symbols, name):
    if name not in symbols:
        raise SystemExit(f"loader map has no {name}")
    return symbols[name]


def name_bytes(name):
    raw = name.encode("ascii")
    if len(raw) > 8:
        raise SystemExit(f"region name {name} is longer than 8 bytes")
    return raw + bytes(8 - len(raw))


class Record:
    def __init__(self, name, kind, offset, span, payload):
        self.name = name
        self.kind = kind
        self.offset = offset
        self.span = span
        self.payload = bytes(payload)
        self.sum16 = sum16(self.payload)
        self.sum32 = sum32(self.payload)
        self.span_sum32 = 0

    def source(self):
        return SOURCES[self.name]


class Image:
    def __init__(self, records, image, body_sum32):
        self.records = records
        self.image = bytes(image)
        self.body_sum32 = body_sum32
        self.sha256 = hashlib.sha256(self.image).hexdigest()


def place(image, offset, payload, span):
    if len(payload) > span:
        raise SystemExit(
            f"payload {len(payload):#x} does not fit in {span:#x} at {offset:#x}"
        )
    end = offset + span
    if offset < 0 or end > DIR_OFFSET:
        raise SystemExit(f"region {offset:#x}+{span:#x} hits the directory")
    image[offset : offset + len(payload)] = payload


def build(smoke_path, loader_path, map_path, system_path):
    smoke = smoke_path.read_bytes()
    loader = loader_path.read_bytes()
    system = system_path.read_bytes()
    symbols = load_symbols(map_path)

    sys_at = need(symbols, "sys_image")
    sys_end = need(symbols, "sys_image_end")
    app_at = need(symbols, "app_image")
    app_end = need(symbols, "app_image_end")
    copier_at = need(symbols, "loader_main")
    image_end = need(symbols, "ca1_end")

    if sys_at != 0:
        raise SystemExit(f"sys_image is {sys_at:#x}, expected 0")
    if app_at != sys_end:
        raise SystemExit(
            f"app_image {app_at:#x} does not follow sys_image_end {sys_end:#x}"
        )
    if not (0 < sys_end < app_end <= copier_at):
        raise SystemExit(
            f"sys_image_end {sys_end:#x} app_image_end {app_end:#x} "
            f"loader_main {copier_at:#x}"
        )
    if copier_at != 0xF000:
        raise SystemExit(f"loader_main is {copier_at:#x}, expected 0xF000")
    if image_end != len(loader) or not (copier_at < image_end <= SLOT):
        raise SystemExit(
            f"loader file is {len(loader):#x} bytes, ca1_end is {image_end:#x}"
        )
    if len(smoke) != SLOT:
        raise SystemExit(f"smoke image is {len(smoke):#x} bytes, expected {SLOT:#x}")
    if len(system) != SLOT:
        raise SystemExit(f"system image is {len(system):#x} bytes, expected {SLOT:#x}")

    hole = loader[app_end:copier_at]
    if any(hole):
        raise SystemExit("loader hole between app_image_end and loader_main is not zero")

    image = bytearray([PAD]) * ROM_SIZE
    place(image, 0x00000, smoke, SLOT)
    place(image, 0x10000, loader, SLOT)
    place(image, 0x20000, system, SLOT)
    place(image, 0x30000, loader[app_at:app_end], SLOT)

    records = [
        Record("reset", KIND_SPAN, 0x00000, SLOT, smoke),
        Record("loader", KIND_SPAN, 0x10000, SLOT, loader),
        Record("system", KIND_SPAN, 0x20000, SLOT, system),
        Record("app0", KIND_SPAN, 0x30000, SLOT, loader[app_at:app_end]),
        Record("app1", KIND_SPAN, 0x40000, SLOT, b""),
        Record("app2", KIND_SPAN, 0x50000, SLOT, b""),
        Record("pad", KIND_SPAN, 0x60000, SLOT, b""),
        Record("ldsys", KIND_SLICE, 0x10000 + sys_at, 0, loader[sys_at:sys_end]),
        Record("ldapp", KIND_SLICE, 0x10000 + app_at, 0, loader[app_at:app_end]),
        Record("hole", KIND_SLICE, 0x10000 + app_end, 0, hole),
        Record("copier", KIND_SLICE, 0x10000 + copier_at, 0, loader[copier_at:image_end]),
    ]
    for record in records:
        if record.kind == KIND_SPAN:
            record.span_sum32 = sum32(image[record.offset : record.offset + record.span])

    body_sum32 = sum32(image)
    write_directory(image, records, body_sum32)
    built = Image(records, image, body_sum32)
    verify_image(built.image)
    return built


def write_directory(image, records, body_sum32):
    # Payloads stop at DIR_OFFSET. The slot is still the erased 0xFF fill.
    if any(byte != PAD for byte in image[DIR_OFFSET:]):
        raise SystemExit("directory slot is not erased before the header is written")
    header = struct.pack(
        "<8sHHHHIIII32s",
        MAGIC,
        VERSION,
        HEADER_BYTES,
        RECORD_BYTES,
        len(records),
        ROM_SIZE,
        DIR_OFFSET,
        DIR_SPAN,
        body_sum32,
        bytes(32),
    )
    if len(header) != HEADER_BYTES:
        raise SystemExit(f"header is {len(header)} bytes")
    image[DIR_OFFSET : DIR_OFFSET + HEADER_BYTES] = header
    for index, record in enumerate(records):
        raw = struct.pack(
            "<8sB3sIIIHHII12s",
            name_bytes(record.name),
            record.kind,
            bytes(3),
            record.offset,
            record.span,
            len(record.payload),
            record.sum16,
            0,
            record.sum32,
            record.span_sum32,
            bytes(12),
        )
        if len(raw) != RECORD_BYTES:
            raise SystemExit(f"record is {len(raw)} bytes")
        at = DIR_OFFSET + HEADER_BYTES + index * RECORD_BYTES
        image[at : at + RECORD_BYTES] = raw


def parse_directory(image):
    if len(image) != ROM_SIZE:
        raise SystemExit(f"ROM is {len(image)} bytes, expected {ROM_SIZE}")
    if image[DIR_OFFSET : DIR_OFFSET + 8] != MAGIC:
        raise SystemExit("directory magic is not SC131ROM")
    (
        version,
        header_bytes,
        record_bytes,
        count,
        rom_size,
        dir_offset,
        dir_span,
        body_sum32,
    ) = struct.unpack_from("<HHHHIIII", image, DIR_OFFSET + 8)
    if version != VERSION or header_bytes != HEADER_BYTES or record_bytes != RECORD_BYTES:
        raise SystemExit(
            f"directory header {version} {header_bytes} {record_bytes}"
        )
    if rom_size != ROM_SIZE or dir_offset != DIR_OFFSET or dir_span != DIR_SPAN:
        raise SystemExit(
            f"directory geometry {rom_size:#x} {dir_offset:#x} {dir_span:#x}"
        )
    if image[DIR_OFFSET + 32 : DIR_OFFSET + HEADER_BYTES] != bytes(32):
        raise SystemExit("directory header reserved bytes are not zero")
    records = []
    for index in range(count):
        at = DIR_OFFSET + HEADER_BYTES + index * RECORD_BYTES
        if at + RECORD_BYTES > DIR_OFFSET + DIR_SPAN:
            raise SystemExit("directory records do not fit")
        (
            raw_name,
            kind,
            _pad3,
            offset,
            span,
            payload_len,
            payload_sum16,
            zero,
            payload_sum32,
            span_sum32,
            _pad12,
        ) = struct.unpack_from("<8sB3sIIIHHII12s", image, at)
        if zero != 0:
            raise SystemExit(f"record {index} reserved halfword is {zero}")
        name = raw_name.split(b"\x00", 1)[0].decode("ascii")
        records.append(
            {
                "name": name,
                "kind": kind,
                "offset": offset,
                "span": span,
                "payload_len": payload_len,
                "sum16": payload_sum16,
                "sum32": payload_sum32,
                "span_sum32": span_sum32,
            }
        )
    used = HEADER_BYTES + count * RECORD_BYTES
    tail = image[DIR_OFFSET + used : DIR_OFFSET + DIR_SPAN]
    if any(byte != PAD for byte in tail):
        raise SystemExit("directory tail is not 0xFF")
    return records, body_sum32


def verify_image(image):
    records, body_sum32 = parse_directory(image)
    blank = bytearray(image)
    blank[DIR_OFFSET : DIR_OFFSET + DIR_SPAN] = bytes([PAD]) * DIR_SPAN
    if sum32(blank) != body_sum32:
        raise SystemExit(
            f"body_sum32 is {body_sum32:#x}, recomputed {sum32(blank):#x}"
        )

    spans = [record for record in records if record["kind"] == KIND_SPAN]
    cursor = 0
    for record in spans:
        if record["offset"] != cursor or record["span"] == 0:
            raise SystemExit(
                f"{record['name']} at {record['offset']:#x} does not tile from {cursor:#x}"
            )
        cursor += record["span"]
        payload = image[record["offset"] : record["offset"] + record["payload_len"]]
        pad = image[
            record["offset"] + record["payload_len"] : record["offset"] + record["span"]
        ]
        if any(byte != PAD for byte in pad):
            raise SystemExit(f"{record['name']} pad is not 0xFF")
        if sum16(payload) != record["sum16"] or sum32(payload) != record["sum32"]:
            raise SystemExit(f"{record['name']} payload checksum mismatch")
        if sum32(image[record["offset"] : record["offset"] + record["span"]]) != record["span_sum32"]:
            raise SystemExit(f"{record['name']} span checksum mismatch")
    if cursor != DIR_OFFSET:
        raise SystemExit(f"span tile ends at {cursor:#x}")

    by_name = {}
    for record in records:
        if record["name"] in by_name:
            raise SystemExit(f"duplicate region {record['name']}")
        by_name[record["name"]] = record
        if record["kind"] == KIND_SLICE:
            if record["span"] != 0 or record["span_sum32"] != 0:
                raise SystemExit(f"{record['name']} slice has a span")
            payload = image[record["offset"] : record["offset"] + record["payload_len"]]
            if sum16(payload) != record["sum16"] or sum32(payload) != record["sum32"]:
                raise SystemExit(f"{record['name']} slice checksum mismatch")
            loader = by_name.get("loader")
            if loader is None:
                raise SystemExit("slice appears before the loader record")
            loader_end = loader["offset"] + loader["payload_len"]
            slice_end = record["offset"] + record["payload_len"]
            if record["offset"] < loader["offset"] or slice_end > loader_end:
                raise SystemExit(f"{record['name']} is outside the loader payload")

    for name in ("reset", "loader", "system", "app0", "app1", "app2", "pad", "ldsys", "ldapp", "hole", "copier"):
        if name not in by_name:
            raise SystemExit(f"missing region {name}")
    if by_name["app0"]["payload_len"] != by_name["ldapp"]["payload_len"]:
        raise SystemExit("app0 and ldapp lengths differ")
    app = image[
        by_name["app0"]["offset"] : by_name["app0"]["offset"] + by_name["app0"]["payload_len"]
    ]
    ldapp = image[
        by_name["ldapp"]["offset"] : by_name["ldapp"]["offset"] + by_name["ldapp"]["payload_len"]
    ]
    if app != ldapp:
        raise SystemExit("app0 bytes are not the loader app_image")
    hole = image[
        by_name["hole"]["offset"] : by_name["hole"]["offset"] + by_name["hole"]["payload_len"]
    ]
    if any(hole):
        raise SystemExit("hole slice is not zero")
    return records, body_sum32


def render_block(built):
    lines = [
        "<!-- BEGIN ROM RECORDS -->",
        "| Region | Offset | Span | Payload | Sum16 | Sum32 | Span sum32 | Kind | Source |",
        "| --- | --- | --- | --- | --- | --- | --- | --- | --- |",
    ]
    for record in built.records:
        kind = "span" if record.kind == KIND_SPAN else "slice"
        lines.append(
            "| {name} | {offset} | {span} | {payload} | {sum16} | {sum32} | {span_sum32} | {kind} | {source} |".format(
                name=record.name,
                offset=hex_width(record.offset, 5),
                span=hex_width(record.span, 5),
                payload=hex_width(len(record.payload), 5),
                sum16=hex_width(record.sum16, 4),
                sum32=hex_width(record.sum32, 8),
                span_sum32=hex_width(record.span_sum32, 8),
                kind=kind,
                source=record.source(),
            )
        )
    lines.append(f"| body_sum32 | {hex_width(built.body_sum32, 8)} |")
    lines.append(f"| sha256 | {built.sha256} |")
    lines.append("<!-- END ROM RECORDS -->")
    return "\n".join(lines) + "\n"


def first_difference(left, right):
    if len(left) != len(right):
        return f"length {len(left)} != {len(right)}"
    for index, (a, b) in enumerate(zip(left, right)):
        if a != b:
            return f"byte {index:#x}: file {a:#04x} rebuilt {b:#04x}"
    return "equal"


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--smoke", required=True, type=pathlib.Path)
    parser.add_argument("--loader", required=True, type=pathlib.Path)
    parser.add_argument("--loader-map", required=True, type=pathlib.Path)
    parser.add_argument("--system", required=True, type=pathlib.Path)
    parser.add_argument("--output", type=pathlib.Path)
    parser.add_argument("--expect", type=pathlib.Path)
    parser.add_argument("--doc", type=pathlib.Path)
    return parser.parse_args()


def main():
    args = parse_args()
    for path in (args.smoke, args.loader, args.loader_map, args.system):
        if not path.is_file():
            raise SystemExit(f"missing {path}")
    built = build(args.smoke, args.loader, args.loader_map, args.system)
    if args.output is not None:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_bytes(built.image)
        print(f"image={len(built.image)} sha256={built.sha256}")
    if args.expect is not None:
        got = args.expect.read_bytes()
        if got != built.image:
            raise SystemExit(f"FAIL: {args.expect} {first_difference(got, built.image)}")
    if args.doc is not None:
        block = render_block(built)
        if block not in args.doc.read_text():
            raise SystemExit("FAIL: layout doc is missing the record block\n" + block)
    if args.expect is not None or args.doc is not None:
        print("PASS")
    elif args.output is None:
        sys.stdout.write(render_block(built))


if __name__ == "__main__":
    main()
