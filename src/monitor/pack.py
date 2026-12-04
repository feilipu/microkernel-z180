#!/usr/bin/env python3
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
