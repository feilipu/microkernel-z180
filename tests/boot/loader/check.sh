#!/bin/sh
# tests/boot/loader/check.sh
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
# Assemble the bank loader and prove it under z88dk-ticks.
# Two runs: the flash/SRAM Lua model, and the built-in Z180 MMU.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$REPO/src/boot"
BUILD_ROOT="${BUILD_ROOT:-$REPO/build}"
PROOF_ROOT="${PROOF_ROOT:-$BUILD_ROOT/proofs}"
BUILD="$BUILD_ROOT/images/boot-loader"
PROOF="$PROOF_ROOT/boot-loader"
TICKS=z88dk-ticks
MODEL="$REPO/tests/models/boot-loader.lua"

mkdir -p "$BUILD" "$PROOF"
rm -f "$PROOF/model-banner.txt" "$PROOF/native-banner.txt" \
    "$PROOF/model-proof.txt" "$PROOF/native-proof.txt" \
    "$PROOF/model-ticks.err" "$PROOF/native-ticks.err" \
    "$BUILD/asm.err" "$PROOF/syms.env"

python3 "$REPO/tools/adapt/bank_loader.py" "$BUILD"
rm -f "$BUILD"/loader.bin "$BUILD"/loader_*.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -I"$BUILD" -I/home/phillip/src/z88dk/lib -O"$BUILD" loader.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi
python3 "$REPO/tools/section_image.py" --build "$BUILD" --stem loader --length 0 \
    --at code_bank0=0 --at code_common=0xF000

BIN="$BUILD/loader.bin"
MAP="$BUILD/loader.map"
if [ ! -f "$BIN" ] || [ ! -f "$MAP" ]; then
    echo "missing loader image" >&2
    exit 1
fi

python3 - "$MAP" "$PROOF/syms.env" << 'PY'
import pathlib, sys
map_path, env_path = map(pathlib.Path, sys.argv[1:])
syms = {}
for line in map_path.read_text().splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=":
        raw = parts[2]
        if raw.startswith("$"):
            raw = raw[1:]
        try:
            syms[parts[0]] = int(raw, 16)
        except ValueError:
            pass
need = [
    "sys_image", "sys_image_end", "app_image", "app_image_end",
    "sys_entry", "app_entry", "sys_key", "sys_probe", "app_probe",
    "bbr_commit", "bbr_reset", "bbr_app", "bbr_back",
    "sys_flash_sum", "sys_ram_sum", "app_flash_sum", "app_ram_sum",
    "KEY_N", "KEY_SUM", "MARK_SYS", "MARK_APP", "APP_RET_VAL",
    "SYS_SENTINEL", "SYS_PROBE_ORIG", "APP_SENTINEL", "APP_PROBE_ORIG",
    "BOUNCE_MAX", "loader_done", "ca1_end",
]
missing = [name for name in need if name not in syms]
if missing:
    sys.stderr.write("missing symbols: " + " ".join(missing) + "\n")
    sys.exit(1)
names = {
    "MK_SYS_LO": "sys_image",
    "MK_SYS_HI": "sys_image_end",
    "MK_APP_LO": "app_image",
    "MK_APP_HI": "app_image_end",
    "MK_SYS_ENTRY": "sys_entry",
    "MK_APP_ENTRY": "app_entry",
    "MK_SYS_PROBE": "sys_probe",
    "MK_APP_PROBE": "app_probe",
    "MK_BBR_COMMIT": "bbr_commit",
    "MK_SYS_FLASH_SUM": "sys_flash_sum",
    "MK_SYS_RAM_SUM": "sys_ram_sum",
    "MK_APP_FLASH_SUM": "app_flash_sum",
    "MK_APP_RAM_SUM": "app_ram_sum",
}
lines = [f"{key}={syms[name]}" for key, name in names.items()]
env_path.write_text("\n".join(lines) + "\n")
PY

set -a
# shellcheck disable=SC1091
. "$PROOF/syms.env"
set +a

# The built-in MMU is selected by -mz180 alone. -b lua replaces it.
echo "+ $TICKS -mz180 -x $MAP -end loader_done -lua $MODEL -no-cycles -counter 40000000 $BIN"
echo "+ MK_BANK_LOADER_BACKEND=native MK_BANK_LOADER_PROOF=$PROOF/native-proof.txt"
set +e
MK_BANK_LOADER_BACKEND=native MK_BANK_LOADER_PROOF="$PROOF/native-proof.txt" \
    "$TICKS" -mz180 -x "$MAP" -end loader_done \
    -lua "$MODEL" -no-cycles -counter 40000000 \
    "$BIN" >"$PROOF/native-banner.txt" 2>"$PROOF/native-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/native-ticks.err"

echo "+ $TICKS -mz180 -b lua -x $MAP -end loader_done -lua $MODEL -no-cycles -counter 40000000 $BIN"
echo "+ MK_BANK_LOADER_BACKEND=model MK_BANK_LOADER_PROOF=$PROOF/model-proof.txt"
set +e
MK_BANK_LOADER_BACKEND=model MK_BANK_LOADER_PROOF="$PROOF/model-proof.txt" \
    "$TICKS" -mz180 -b lua -x "$MAP" -end loader_done \
    -lua "$MODEL" -no-cycles -counter 40000000 \
    "$BIN" >"$PROOF/model-banner.txt" 2>"$PROOF/model-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/model-ticks.err"

python3 - "$BIN" "$MAP" "$REPO/src/boot/smoke.asm" \
    "$PROOF/model-banner.txt" "$PROOF/native-banner.txt" \
    "$PROOF/model-proof.txt" "$PROOF/native-proof.txt" \
    "$PROOF/model-ticks.err" "$PROOF/native-ticks.err" << 'PY'
import pathlib, re, sys

(bin_path, map_path, smoke_path, model_banner_path, native_banner_path,
 model_proof_path, native_proof_path, model_err_path, native_err_path) = map(pathlib.Path, sys.argv[1:])

blob = bin_path.read_bytes()
smoke = smoke_path.read_text()
model_banner = model_banner_path.read_text(errors="replace")
native_banner = native_banner_path.read_text(errors="replace")
model_err = model_err_path.read_text(errors="replace")
native_err = native_err_path.read_text(errors="replace")
model_proof = model_proof_path.read_text() if model_proof_path.exists() else ""
native_proof = native_proof_path.read_text() if native_proof_path.exists() else ""
fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

def syms_of(text):
    found = {}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) >= 3 and parts[1] == "=":
            raw = parts[2][1:] if parts[2].startswith("$") else parts[2]
            try:
                found[parts[0]] = int(raw, 16)
            except ValueError:
                pass
    return found

syms = syms_of(map_path.read_text())

def need_at(name, addr):
    need(syms.get(name) == addr, f"{name} {syms.get(name)}")

need_at("__code_bank0_head", 0)
need_at("__code_common_head", 0xF000)
need(syms.get("__code_user_head") == syms.get("__code_bank0_tail"),
     f"code_user {syms.get('__code_user_head')} "
     f"code_bank0 tail {syms.get('__code_bank0_tail')}")
need(syms.get("app_image") == syms.get("sys_image_end"),
     f"app_image {syms.get('app_image')} sys_image_end {syms.get('sys_image_end')}")
need(syms.get("app_image_end", 0x10000) <= 0xF000,
     f"app_image_end {syms.get('app_image_end')}")
for name in ("loader_main", "bounce", "bbr_commit", "bbr_app", "bbr_back"):
    addr = syms.get(name)
    need(addr is not None and addr >= 0xF000, f"{name} {addr} below common")
ca1_end = syms.get("ca1_end")
need(ca1_end is not None and ca1_end <= 0xFFDE - 128, f"ca1_end {ca1_end}")
live = []
for name, addr in syms.items():
    if name.startswith("__") and name.endswith("_size") and name != "__size" and addr:
        sec = name[2:-5]
        if sec not in ("code_bank0", "code_user", "code_common"):
            live.append(sec)
need(not live, "unexpected section " + ",".join(live))

def phys(bbr, logical):
    page = (logical >> 12) & 0xF
    return (((bbr + page) & 0xFF) << 12) | (logical & 0xFFF)

def sum16(data):
    return sum(data) & 0xFFFF

def parse_proof(text):
    fields = {}
    bbr = []
    fetches = []
    for line in text.splitlines():
        if line.startswith("BBR "):
            item = {}
            for part in line.split()[1:]:
                key, value = part.split("=", 1)
                item[key] = value
            bbr.append(item)
        elif line.startswith("FETCH "):
            item = {}
            for part in line.split()[1:]:
                key, value = part.split("=", 1)
                item[key] = value
            fetches.append(item)
        elif "=" in line and not line.startswith("BBR") and not line.startswith("FETCH"):
            # Single-field lines, plus the CBAR/CBR group.
            if line.startswith("CBAR="):
                for part in line.split():
                    key, value = part.split("=", 1)
                    fields[key] = value
            elif " " not in line:
                key, value = line.split("=", 1)
                fields[key] = value
            else:
                key, value = line.split("=", 1)
                fields[key] = value
    fields["bbr"] = bbr
    fields["fetches"] = fetches
    return fields

banner_re = re.compile(
    r"^COPY SYS=([0-9A-F]{4})/([0-9A-F]{4}) "
    r"APP=([0-9A-F]{4})/([0-9A-F]{4}) "
    r"CHUNKS=([0-9A-F]{2}) "
    r"BBR=([0-9A-F]{2}) "
    r"AT=([0-9A-F]{4}) "
    r"SUM=([0-9A-F]{2}) "
    r"MARK=([0-9A-F]{2}) "
    r"AMARK=([0-9A-F]{2}) "
    r"ARET=([0-9A-F]{2}) "
    r"PROBE=([0-9A-F]{2})/([0-9A-F]{2})/([0-9A-F]{2}) "
    r"APROBE=([0-9A-F]{2})/([0-9A-F]{2})/([0-9A-F]{2}) "
    r"BACK=([0-9A-F]{2})\n$"
)

need("counter limit" not in model_err, "model ticks hit the cycle counter")
need("counter limit" not in native_err, "native ticks hit the cycle counter")
need("ticks_exit=0" in model_err, "model ticks exit:\n" + model_err)
need("ticks_exit=0" in native_err, "native ticks exit:\n" + native_err)
need(model_banner == native_banner, "banners differ:\n" + model_banner + "\n" + native_banner)

match = banner_re.match(model_banner)
need(match is not None, "banner mismatch:\n" + model_banner)
if match:
    (sys_f, sys_r, app_f, app_r, chunks, bbr, at, run_sum, mark, amark, aret,
     p_ram, p_flash, p_ram2, a_ram, a_flash, a_ram2, back) = match.groups()
    sys_image = blob[syms["sys_image"]:syms["sys_image_end"]]
    app_image = blob[syms["app_image"]:syms["app_image_end"]]
    bounce = syms["BOUNCE_MAX"]
    expect_chunks = (
        (len(sys_image) + bounce - 1) // bounce
        + (len(app_image) + bounce - 1) // bounce
    )
    key = blob[syms["sys_key"]:syms["sys_key"] + syms["KEY_N"]]
    need(int(sys_f, 16) == int(sys_r, 16), "system checksums differ")
    need(int(app_f, 16) == int(app_r, 16), "app checksums differ")
    need(int(sys_f, 16) == sum16(sys_image), f"system sum {sys_f} != {sum16(sys_image):04X}")
    need(int(app_f, 16) == sum16(app_image), f"app sum {app_f} != {sum16(app_image):04X}")
    need(int(sys_f, 16) != 0 and int(app_f, 16) != 0, "checksum is zero")
    need(int(chunks, 16) == expect_chunks, f"chunks {chunks} != {expect_chunks}")
    need(bbr == "80" and back == "80", f"BBR {bbr} back {back}")
    need(int(at, 16) == syms["bbr_commit"], f"AT {at} != {syms['bbr_commit']:04X}")
    need(int(run_sum, 16) == (sum(key) & 0xFF), f"SUM {run_sum}")
    need(int(run_sum, 16) == syms["KEY_SUM"], "SUM != KEY_SUM")
    need(int(mark, 16) == syms["MARK_SYS"], "MARK")
    need(int(amark, 16) == syms["MARK_APP"], "AMARK")
    need(int(aret, 16) == syms["APP_RET_VAL"], "ARET")
    need(int(p_ram, 16) == syms["SYS_SENTINEL"], "probe ram")
    need(int(p_ram2, 16) == syms["SYS_SENTINEL"], "probe ram again")
    need(int(p_flash, 16) == blob[syms["sys_probe"]], "probe flash")
    need(blob[syms["sys_probe"]] == syms["SYS_PROBE_ORIG"], "probe origin")
    need(int(a_ram, 16) == syms["APP_SENTINEL"], "app probe ram")
    need(int(a_ram2, 16) == syms["APP_SENTINEL"], "app probe ram again")
    need(int(a_flash, 16) == blob[syms["app_probe"]], "app probe flash")
    need(blob[syms["app_probe"]] == syms["APP_PROBE_ORIG"], "app probe origin")
    need(len(sys_image) > bounce and len(app_image) > bounce, "image shorter than one chunk")
    need(syms["sys_image_end"] > 0x1000, "system image stays inside page 0")
    need(syms["app_entry"] >= 0x1000, "app entry stays inside page 0")

# N2 on the loader preamble: the only BBR write below Common Area 1 is the reset value.
out_bbr = bytes([0xED, 0x39, 0xF9])
sites = [i for i in range(len(blob) - 2) if blob.startswith(out_bbr, i)]
low_sites = [i for i in sites if i < 0xF000]
need(low_sites == [syms["bbr_reset"]], "low BBR writes " + ", ".join(hex(i) for i in low_sites))
need(all(blob[i - 1] == 0xAF for i in low_sites), "low BBR write is not xor a")
need(all(i >= 0xF000 for i in sites if i != syms["bbr_reset"]), "system BBR written below common")
need(blob[syms["bbr_commit"]:syms["bbr_commit"] + 3] == out_bbr, "bbr_commit is not out0 (BBR)")
need(blob[syms["bbr_commit"] - 2:syms["bbr_commit"]] == bytes([0x3E, 0x80]), "commit does not load 0x80")
need(blob.count(bytes([0x3E, 0xF0, 0xED, 0x39, 0xFA])) == 1, "CBAR write is not the single 0xF0")
need(bytes([0x3E, 0xE0, 0xED, 0x39, 0xFA]) not in blob, "CBAR 0xE0 is present")
need(blob[0:3] == bytes([0x3E, 0xC0, 0xC3]), "page-zero entry is not ld a,0xC0 / jp")
need(b"Z88DK" in blob[:0x30], "page-zero signature missing")

# The smoke image keeps the reset BBR. It never loads the system-bank value.
need("out0 (BBR), a" in smoke, "smoke image has no BBR write")
need("ld a, 0x80" not in smoke, "smoke image loads BBR 0x80")
need("BBR stays 0x00" in smoke, "smoke image dropped the N2 comment")

model = parse_proof(model_proof)
native = parse_proof(native_proof)

def bbr_pairs(proof):
    return [(item["pc"], item["val"]) for item in proof.get("bbr", [])]

need(bbr_pairs(model) == bbr_pairs(native), "BBR traces differ between MMUs")
need(model.get("FLASH_WRITES") == "0", "flash writes " + model.get("FLASH_WRITES", ""))
need(model.get("FLASH_FETCH_AFTER") == "0", "executed from flash after commit")
need(model.get("SYS_MISMATCH") == "0", "system copy mismatch")
need(model.get("APP_MISMATCH") == "0", "app copy mismatch")
need(model.get("CBAR") == "F0" and model.get("CBR") == "F0", "final MMU " + str(model.get("CBAR")) + " " + str(model.get("CBR")))
need(model.get("ICR") == "C0", "ICR " + model.get("ICR", ""))

commit = None
for line in model_proof.splitlines():
    if line.startswith("COMMIT "):
        commit = line
need(commit is not None and "missing" not in (commit or ""), "commit line missing: " + str(commit))
if commit and "missing" not in commit:
    parts = dict(part.split("=", 1) for part in commit.split()[1:])
    need(int(parts["pc"], 16) == syms["bbr_commit"], "commit pc")
    need(parts["val"] == "80", "commit val")
    need(parts["sys_flash"] == parts["sys_ram"], "commit system sums")
    need(parts["app_flash"] == parts["app_ram"], "commit app sums")
    need(int(parts["sys_flash"], 16) == sum16(blob[syms["sys_image"]:syms["sys_image_end"]]), "commit system sum")
    need(int(parts["app_flash"], 16) == sum16(blob[syms["app_image"]:syms["app_image_end"]]), "commit app sum")

def unhex(text):
    return bytes(int(text[i:i + 2], 16) for i in range(0, len(text), 2))

if "SYS_FLASH" in model and "SYS_SRAM" in model and "APP_FLASH" in model and "APP_SRAM" in model:
    sys_flash = unhex(model["SYS_FLASH"])
    sys_sram = unhex(model["SYS_SRAM"])
    app_flash = unhex(model["APP_FLASH"])
    app_sram = unhex(model["APP_SRAM"])
    need(sys_flash == blob[syms["sys_image"]:syms["sys_image_end"]], "SYS_FLASH is not the image")
    need(sys_sram == sys_flash, "SYS_SRAM differs")
    need(app_flash == blob[syms["app_image"]:syms["app_image_end"]], "APP_FLASH is not the image")
    need(app_sram == app_flash, "APP_SRAM differs")
    # Show the page-1 marker and the two texts, not the whole pad.
    page1 = sys_flash[0x1000:0x1004]
    need(page1 == bytes([0x10, 0x01, 0x11, 0x21]), "page-1 marker " + page1.hex())
else:
    need(False, "SYS_FLASH missing")

need(model.get("FINAL_SYS_FLASH") == f"{syms['SYS_PROBE_ORIG']:02X}", "final flash probe")
need(model.get("FINAL_SYS_SRAM") == f"{syms['SYS_SENTINEL']:02X}", "final sram probe")
need(model.get("FINAL_APP_FLASH") == f"{syms['APP_PROBE_ORIG']:02X}", "final app flash probe")
need(model.get("FINAL_APP_SRAM") == f"{syms['APP_SENTINEL']:02X}", "final app sram probe")

fetches = model.get("fetches", [])
need(len(fetches) > 0, "no fetches after commit")
if fetches:
    first = fetches[0]
    need(int(first["log"], 16) == syms["sys_entry"], "first RAM fetch " + first["log"])
    need(int(first["phys"], 16) == phys(0x80, syms["sys_entry"]), "first RAM phys " + first.get("phys", ""))
    need(first["bbr"] == "80", "first RAM bbr")
sys_hits = [item for item in fetches if int(item["log"], 16) == syms["sys_entry"]]
app_hits = [item for item in fetches if int(item["log"], 16) == syms["app_entry"]]
need(len(sys_hits) >= 1, "sys_entry was not fetched")
need(len(app_hits) >= 1, "app_entry was not fetched")
if sys_hits:
    need(int(sys_hits[0]["phys"], 16) == phys(0x80, syms["sys_entry"]), "sys_entry phys")
    need(sys_hits[0]["bbr"] == "80", "sys_entry bbr")
if app_hits:
    need(int(app_hits[0]["phys"], 16) == phys(0x90, syms["app_entry"]), "app_entry phys")
    need(app_hits[0]["bbr"] == "90", "app_entry bbr")
for item in fetches:
    need(int(item["phys"], 16) >= 0x80000, "fetch below SRAM " + item.get("phys", ""))

pairs = bbr_pairs(model)
need(len(pairs) > 0 and pairs[0] == (f"{syms['bbr_reset']:04X}", "00"), "first BBR write " + str(pairs[:1]))
nonzero_low = [pc for pc, val in pairs if val != "00" and int(pc, 16) < 0xF000]
need(nonzero_low == [], "BBR left reset before common code " + str(nonzero_low))
commit_hits = [(pc, val) for pc, val in pairs if int(pc, 16) == syms["bbr_commit"]]
need(commit_hits == [(f"{syms['bbr_commit']:04X}", "80")], "commit trace " + str(commit_hits))
# The commit is the first time execution stays in the system bank. Earlier
# 0x80 writes are the copy and the checksum read-back, and each is followed
# by a return to 0 before this PC.
seen_commit = False
open_sys = False
for pc, val in pairs:
    if int(pc, 16) == syms["bbr_commit"]:
        seen_commit = True
        need(not open_sys, "system bank was left selected before the commit")
        open_sys = True
        continue
    if not seen_commit and val == "80":
        open_sys = True
    elif not seen_commit and val == "00":
        open_sys = False

cycles = model.get("CYCLES", "")
need(cycles.isdigit() and int(cycles) > 0, "cycles " + cycles)

print("BANNER")
print(model_banner, end="" if model_banner.endswith("\n") else "\n")
print(f"CYCLES={cycles}")
print(f"SYS_BYTES={syms['sys_image_end'] - syms['sys_image']}")
print(f"APP_BYTES={syms['app_image_end'] - syms['app_image']}")
print(f"BBR_WRITES={len(pairs)}")
print(f"SYS_ENTRY_PHYS={phys(0x80, syms['sys_entry']):05X}")
print(f"APP_ENTRY_PHYS={phys(0x90, syms['app_entry']):05X}")
print(f"IMAGE_BYTES={len(blob)}")
if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("PASS")
PY
