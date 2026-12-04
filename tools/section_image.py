#!/usr/bin/env python3
# tools/section_image.py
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
"""Copy z80asm section runs into the image z88dk-ticks loads at 0.

z88dk-z80asm -b writes one binary per section that has an ORG, and a
zero-length combined file when a later section has its own ORG. Two
ORG sections are two files even when the second head equals the first
tail. A section with no ORG appends to the previous ORG file and does
not get a file of its own. The ORG is the address. This script does
not choose one. It copies those files into a flat image and rejects a
head that is not the address named on the command line.

The three map symbols __head, __size, and __tail are the linker's
span from address 0 through the highest byte. They are not a section
and they are not code. An addr symbol with an empty section field is
unsectioned code, data, or bss, and the image is rejected.
"""

import argparse
import pathlib
import sys

SPAN = {"__head", "__size", "__tail"}


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", required=True, type=pathlib.Path)
    parser.add_argument("--stem", required=True)
    parser.add_argument("--length", required=True)
    parser.add_argument("--at", action="append", default=[])
    parser.add_argument("--tail", action="append", default=[])
    parser.add_argument("--before", action="append", default=[])
    return parser.parse_args()


def parse_int(text):
    text = text.strip().lower()
    return int(text, 16) if text.startswith("0x") else int(text, 10)


def parse_pair(text):
    if "=" not in text:
        raise SystemExit(f"expected name=addr, got {text}")
    name, raw = text.split("=", 1)
    return name.strip(), parse_int(raw)


def load_records(path):
    records = []
    for line in path.read_text().splitlines():
        if "=" not in line or ";" not in line:
            continue
        left, right = line.split(";", 1)
        name = left.split("=")[0].strip()
        raw = left.split("=", 1)[1].strip()
        if not raw.startswith("$"):
            continue
        try:
            addr = int(raw[1:], 16)
        except ValueError:
            continue
        fields = [part.strip() for part in right.split(",")]
        kind = fields[0] if fields else ""
        section = fields[4] if len(fields) > 4 else ""
        records.append((name, addr, kind, section))
    return records


def sections_of(records):
    found = {}
    for name, addr, _kind, _section in records:
        if name in SPAN or not name.startswith("__"):
            continue
        for suffix in ("_head", "_size", "_tail"):
            if name.endswith(suffix):
                sec = name[2 : -len(suffix)]
                if sec:
                    found.setdefault(sec, {})[suffix[1:]] = addr
                break
    out = {}
    for name, info in found.items():
        if set(info) != {"head", "size", "tail"}:
            continue
        if info["tail"] != info["head"] + info["size"]:
            raise SystemExit(
                f"{name} head {info['head']:#x} size {info['size']:#x} "
                f"tail {info['tail']:#x}"
            )
        out[name] = info
    return out


def unsectioned(records):
    bad = []
    for name, addr, kind, section in records:
        if kind != "addr" or section or name in SPAN:
            continue
        bad.append(f"{name} at {addr:#x}")
    return bad


def runs_of(sections):
    live = [
        (name, info)
        for name, info in sections.items()
        if info["size"] > 0
    ]
    live.sort(key=lambda item: item[1]["head"])
    runs = []
    for name, info in live:
        if runs and info["head"] == runs[-1][-1][1]["tail"]:
            runs[-1].append((name, info))
            continue
        if runs and info["head"] < runs[-1][-1][1]["tail"]:
            prev = runs[-1][-1]
            raise SystemExit(
                f"{name} at {info['head']:#x} overlaps {prev[0]} "
                f"ending {prev[1]['tail']:#x}"
            )
        runs.append([(name, info)])
    return runs


def run_blob(build, stem, run, span):
    """Load one contiguous address run.

    A section with its own ORG is its own file, even when the next
    ORG starts at this section's tail. A section with no ORG has no
    file: its bytes are at the end of the previous ORG file. A
    zero-length placeholder file is not that section.
    """
    blob = bytearray()
    index = 0
    while index < len(run):
        name, info = run[index]
        path = build / f"{stem}_{name}.bin"
        if not path.exists() or path.stat().st_size == 0:
            raise SystemExit(f"missing {stem}_{name}.bin for {name}")
        data = path.read_bytes()
        if len(data) == info["size"]:
            blob.extend(data)
            index += 1
            continue
        covered = info["size"]
        nxt = index + 1
        while nxt < len(run) and covered < len(data):
            _nname, ninfo = run[nxt]
            npath = build / f"{stem}_{_nname}.bin"
            own = (
                npath.exists()
                and npath.stat().st_size == ninfo["size"]
                and ninfo["size"] > 0
            )
            if own:
                break
            covered += ninfo["size"]
            nxt += 1
        if covered != len(data):
            raise SystemExit(
                f"{path.name} is {len(data)} bytes, "
                f"{name} through {run[nxt - 1][0]} is {covered}"
            )
        blob.extend(data)
        index = nxt
    if len(blob) != span:
        raise SystemExit(
            f"run {run[0][0]} stitched {len(blob)} bytes, span is {span}"
        )
    return bytes(blob)


def build_image(build, stem, length, ats, tails, befores):
    map_path = build / f"{stem}.map"
    if not map_path.is_file():
        raise SystemExit(f"missing {map_path}")
    records = load_records(map_path)
    stray = unsectioned(records)
    if stray:
        raise SystemExit("unsectioned addr: " + ", ".join(stray))
    sections = sections_of(records)
    for name, addr in ats:
        info = sections.get(name)
        if info is None:
            raise SystemExit(f"section {name} is missing")
        if info["head"] != addr:
            raise SystemExit(
                f"{name} head {info['head']:#x}, expected {addr:#x}"
            )
    for name, addr in tails:
        info = sections.get(name)
        if info is None or info["tail"] != addr:
            got = None if info is None else info["tail"]
            raise SystemExit(f"{name} tail {got}, expected {addr:#x}")
    for name, addr in befores:
        info = sections.get(name)
        if info is None or info["tail"] > addr:
            got = None if info is None else info["tail"]
            raise SystemExit(f"{name} tail {got} is past {addr:#x}")
    runs = runs_of(sections)
    highest = 0
    for run in runs:
        highest = max(highest, run[-1][1]["tail"])
    if length == 0:
        length = highest
    if highest > length:
        raise SystemExit(f"section tail {highest:#x} is past {length:#x}")
    image = bytearray(length)
    for run in runs:
        start = run[0][1]["head"]
        end = run[-1][1]["tail"]
        blob = run_blob(build, stem, run, end - start)
        image[start:end] = blob
    return bytes(image), sections


def main():
    args = parse_args()
    args.build = args.build.resolve()
    image, sections = build_image(
        args.build,
        args.stem,
        parse_int(str(args.length)),
        [parse_pair(item) for item in args.at],
        [parse_pair(item) for item in args.tail],
        [parse_pair(item) for item in args.before],
    )
    out = args.build / f"{args.stem}.bin"
    out.write_bytes(image)
    names = sorted(sections, key=lambda name: (sections[name]["head"], name))
    for name in names:
        info = sections[name]
        if info["size"] == 0:
            continue
        print(
            f"section {name} head={info['head']:04x} "
            f"size={info['size']:04x} tail={info['tail']:04x}"
        )
    print(f"image={len(image)}")


if __name__ == "__main__":
    main()
