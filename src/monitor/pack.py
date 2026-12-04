#!/usr/bin/env python3
# src/monitor/pack.py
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
"""Build a 512 KiB image: the shell at address 0, the committed ROM after it."""

import argparse
import hashlib
import pathlib


def parse_args():
    repo = pathlib.Path(__file__).resolve().parents[2]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "monitor",
        nargs="?",
        type=pathlib.Path,
        default=repo / "build" / "images" / "monitor" / "monitor.bin",
    )
    parser.add_argument(
        "--output",
        type=pathlib.Path,
        default=repo / "build" / "images" / "monitor" / "sc131-yash.bin",
    )
    return parser.parse_args()


def main():
    args = parse_args()
    monitor = args.monitor.read_bytes()
    if len(monitor) != 65536:
        raise SystemExit(f"monitor image is {len(monitor)} bytes")
    repo = pathlib.Path(__file__).resolve().parents[2]
    base = (repo / "rom" / "sc131.bin").read_bytes()
    if len(base) != 524288:
        raise SystemExit(f"rom/sc131.bin is {len(base)} bytes")
    image = monitor + base[65536:]
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(image)
    print(f"{len(image)} {hashlib.sha256(image).hexdigest()} {args.output}")


if __name__ == "__main__":
    main()
