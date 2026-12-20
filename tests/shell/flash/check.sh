#!/bin/sh
# tests/shell/flash/check.sh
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
#
# Standalone flash proof. The shell model carries an SST39SF040. The
# run programs a 128-byte file at 0x10000, then checks a fault halt and
# the user-error refusals. No file is burned.

set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
BUILD="${BUILD_ROOT:-$REPO/build}/images/monitor"
PROOF="${PROOF_ROOT:-$REPO/build/proofs}/shell-flash"
TICKS=$(sh "$REPO/tests/host/ticks.sh")
MODEL="$REPO/tests/models/shell-monitor.lua"
: "${CPM_IDE:?Set CPM_IDE to a checkout of https://github.com/feilipu/CPM-IDE}"

mkdir -p "$BUILD" "$PROOF"
make -C "$REPO/src/monitor" >/dev/null

python3 - "$BUILD/monitor.bin" "$PROOF" << 'PY'
import pathlib, sys
image = pathlib.Path(sys.argv[1]).read_bytes()
proof = pathlib.Path(sys.argv[2])
proof.joinpath("flash-file.bin").write_bytes(
    bytes([(0x40 + i) & 0xFF for i in range(128)]))
proof.joinpath("empty.bin").write_bytes(b"")
proof.joinpath("big.bin").write_bytes(
    bytes([(i * 7 + 3) & 0xFF for i in range(0x11000)]))
proof.joinpath("sector0.bin").write_bytes(image[:0x1000])
PY

run_case() {
    name=$1
    script=$2
    xfer=$3
    end=$4
    fail=${5:-}
    rm -f "$PROOF/card-$name.bin" "$PROOF/card-$name.bin.abort" \
        "$PROOF/stats-$name.txt" "$PROOF/banner-$name.txt" \
        "$PROOF/err-$name.txt"
    set +e
    MK_MON_CARD="$PROOF/card-$name.bin" \
    MK_MON_SCRIPT="$script" \
    MK_MON_XFER0="$xfer" \
    MK_MON_FLASH=1 \
    MK_MON_FLASH_DUMP="$PROOF/stats-$name.txt" \
    MK_MON_FLASH_FAIL="$fail" \
        "$TICKS" -mz180 -x "$BUILD/monitor.map" -end "$end" -int 800 \
        -lua "$MODEL" -no-cycles -counter 700000000 "$BUILD/monitor.bin" \
        >"$PROOF/banner-$name.txt" 2>"$PROOF/err-$name.txt"
    rc=$?
    set -e
    echo "ticks_exit=$rc" >>"$PROOF/err-$name.txt"
}

BASE='format yes|format yes|format yes|mkcpm SYS|cd SYS/A'
run_case success "$BASE|xget FLASH.BIN|flash FLASH.BIN 10000|halt" \
    "$PROOF/flash-file.bin" mon_done
run_case failure "$BASE|xget FLASH.BIN|flash FLASH.BIN 10000" \
    "$PROOF/flash-file.bin" fc_halt 10005
run_case guards "$BASE|xget BIG.BIN|flash BIG.BIN 1|flash BIG.BIN 80000|flash BIG.BIN 1000 extra|flash BIG.BIN G|flash BIG.BIN 1000|halt" \
    "$PROOF/big.bin" mon_done
run_case bank7 "$BASE|xget FLASH.BIN|cd /|cpm SYS 7|exit|cd SYS/A|flash FLASH.BIN 10000|halt" \
    "$PROOF/flash-file.bin" mon_done
run_case sector0 "$BASE|xget S0.BIN|flash S0.BIN|halt" \
    "$PROOF/sector0.bin" mon_done
run_case empty "$BASE|xget EMPTY.BIN|flash EMPTY.BIN 10000|halt" \
    "$PROOF/empty.bin" mon_done

python3 - "$PROOF" << 'PY'
import pathlib, sys
proof = pathlib.Path(sys.argv[1])
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

def text(name):
    return (proof / f"banner-{name}.txt").read_text(errors="replace")

def err(name):
    return (proof / f"err-{name}.txt").read_text(errors="replace")

def stats(name):
    path = proof / f"stats-{name}.txt"
    if not path.exists():
        return {}
    out = {}
    for line in path.read_text().splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            out[key] = value
    return out

def clean(name):
    need("ticks_exit=0" in err(name), f"{name} exit:\n" + err(name))
    need("counter limit" not in err(name), f"{name} counter limit:\n" + err(name))

def no_program(name):
    body = text(name)
    need("Programmed " not in body, f"{name} programmed")
    stats_ = stats(name)
    need(int(stats_.get("ERASES", "0")) == 0, f"{name} erased")
    need(int(stats_.get("PROGS", "0")) == 0, f"{name} wrote")

body = text("success")
clean("success")
for needle in ("flash: last sector is partial; tail becomes 0xFF",
               "Retype yes to program the chip.", "Programmed 128 bytes"):
    need(needle in body, f"success missing {needle!r}")
st = stats("success")
need(st.get("ERASES") == "1", f"success erases {st.get('ERASES')}")
need(st.get("ERASE_AT") == "010000", f"success erase at {st.get('ERASE_AT')}")
need(st.get("PROGS") == "128", f"success progs {st.get('PROGS')}")
need(st.get("PROG_LO") == "010000", f"success lo {st.get('PROG_LO')}")
need(st.get("PROG_HI") == "01007F", f"success hi {st.get('PROG_HI')}")
sector = bytes.fromhex(st.get("SECTOR", ""))
want = bytes([(0x40 + i) & 0xFF for i in range(128)])
need(len(sector) == 0x1000, f"success sector length {len(sector)}")
need(sector[:128] == want, "success file bytes differ")
need(sector[128:] == b"\xFF" * (0x1000 - 128), "success tail is not 0xFF")

body = text("failure")
clean("failure")
need("flash: verify 010005" in body, "failure address missing")
need("Programmed " not in body, "failure reported success")
st = stats("failure")
need(st.get("ERASES") == "1", f"failure erases {st.get('ERASES')}")
need(st.get("PROGS") == "6", f"failure progs {st.get('PROGS')}")
sector = bytes.fromhex(st.get("SECTOR", ""))
need(len(sector) == 0x1000 and sector[:5] == want[:5],
     "failure bytes before the fault differ")
need(sector[5:6] == b"\xFF", "failure byte was programmed")

body = text("guards")
clean("guards")
for needle in ("flash: offset must be a multiple of 4096",
               "flash: offset must be below 0x80000",
               "flash: unexpected argument",
               "flash: offset needs 1-5 hex digits",
               "flash: more than 64 KB to stage"):
    need(needle in body, f"guards missing {needle!r}")
no_program("guards")

body = text("bank7")
clean("bank7")
need("flash: bank 7 holds a client; rmb 7 first" in body,
     "bank 7 refusal missing")
no_program("bank7")

body = text("sector0")
clean("sector0")
need("flash: sector 0 matches; nothing to program" in body,
     "sector 0 match message missing")
no_program("sector0")

body = text("empty")
clean("empty")
need("flash: file is empty" in body, "empty file message missing")
no_program("empty")

if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("shell flash PASS")
PY
