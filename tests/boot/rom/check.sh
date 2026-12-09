#!/bin/sh
# tests/boot/rom/check.sh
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
# Assemble the sector-0 boot ROM and prove the boot decision, the receive
# path, and the program bounds. pack_product.py builds a stub socket.
# That stub is not the seated image. The plan stage packs the shipped
# layout into the proof directory and runs it to the shell prompt.
# Neither file is burned.
set -eu

HERE=$(dirname "$(readlink -f "$0")")
REPO=$(readlink -f "$HERE/../../..")
ROOT="$REPO/src/boot"
BUILD="$REPO/build/images/boot-rom"
PROOF="$REPO/build/proofs/boot-rom"
TICKS=$(sh "$REPO/tests/host/ticks.sh")
MODEL="$REPO/tests/models/boot-rom.lua"

mkdir -p "$BUILD" "$PROOF"
rm -f "$BUILD"/*.bin "$BUILD"/*.map "$BUILD"/*.o "$BUILD"/*.sym "$BUILD"/asm.err
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -O"$BUILD" \
    bootrom.asm payload.asm kernelstub.asm shellstub.asm ) 2>"$BUILD/asm.err"
if [ -s "$BUILD/asm.err" ]; then
    echo "assembler warnings or errors:" >&2
    cat "$BUILD/asm.err" >&2
    exit 1
fi

python3 "$REPO/tools/pack_product.py" \
    --boot "$BUILD/bootrom_code_boot.bin" \
    --payload "$BUILD/bootrom_code_payload.bin" \
    --kernel "$BUILD/bootrom_code_kernel.bin" \
    --shell "$BUILD/bootrom_code_shell.bin" \
    --out "$BUILD/socket.bin"

python3 - "$BUILD" "$PROOF" "$MODEL" "$TICKS" << 'PY'
import os, pathlib, re, subprocess, sys

build, proof, model, ticks = map(pathlib.Path, sys.argv[1:])
boot = (build / "bootrom_code_boot.bin").read_bytes()
payload = (build / "bootrom_code_payload.bin").read_bytes()
kernel = (build / "bootrom_code_kernel.bin").read_bytes()
shell = (build / "bootrom_code_shell.bin").read_bytes()
socket = (build / "socket.bin").read_bytes()
text = (build / "bootrom.map").read_text()
syms = {}
for line in text.splitlines():
    parts = line.split()
    if len(parts) >= 3 and parts[1] == "=":
        raw = parts[2][1:] if parts[2].startswith("$") else parts[2]
        try:
            syms[parts[0]] = int(raw, 16)
        except ValueError:
            pass

fail = []

def need(cond, msg):
    if not cond:
        fail.append(msg)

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

need(crc16(b"123456789") == 0x29B1, "CCITT-FALSE vector")
need(crc16(b"123456789", 0) == 0x31C3, "XMODEM CRC vector")
need(len(boot) <= 4096, f"boot ROM {len(boot)}")
need(syms.get("boot_end", 0x10000) <= 0x0E00, f"boot_end {syms.get('boot_end')}")
need(syms.get("fl_reset") == 0x007B, "fl_reset address")
need(boot[0x7B:0x85] == bytes.fromhex("afed39f8ed39f9c30000"), "fl_reset bytes")
need(boot[0] == 0xC3 and boot[3] == 0xC3, "reset vectors")
need(syms.get("burn_enter") == boot[4] + boot[5] * 256, "burn vector")
need(syms.get("sst_end", 0) - syms.get("sst_op", 0) == syms.get("STUB_LEN", -1), "stub length")
need(0 < syms.get("STUB_LEN", 0) <= 24, "stub longer than save_buf")
at = 0
chip_erase = False
while True:
    at = boot.find(bytes([0x3E, 0x10]), at)
    if at < 0:
        break
    if at + 2 >= len(boot) or boot[at + 2] != 0x32:
        chip_erase = True
    at += 1
need(not chip_erase, "chip-erase command 0x10")
need(len(socket) == 524288, f"socket {len(socket)}")
need(socket[:len(boot)] == boot, "socket sector 0")
need(socket[0x1000] == 0xC3 and socket[0x1003:0x1007] == b"SCB1", "socket header")
need(socket[0x0F000:0x0F000 + len(kernel)] == kernel, "stub pack kernel placement")
need(socket[0x11000:0x11000 + len(shell)] == shell, "stub pack shell placement")
need(socket[0x20000:0x20004] == b"CPM1", "stub pack CPM1 marker")
span = socket[0x1000:0x20004]
span_crc = bytearray(span)
span_crc[0x0A] = 0
span_crc[0x0B] = 0
need(crc16(span_crc) == socket[0x100A] + socket[0x100B] * 256, "socket CRC")
length = socket[0x1007] + socket[0x1008] * 256 + socket[0x1009] * 65536
need(length == 0x1F004, f"stub pack length {length:#x}")

def header(body, length):
    blob = bytearray(length)
    blob[0:3] = bytes([0xC3, 0x0C, 0x10])
    blob[3:7] = b"SCB1"
    blob[7] = length & 0xFF
    blob[8] = (length >> 8) & 0xFF
    blob[9] = (length >> 16) & 0xFF
    blob[12:12 + len(body)] = body
    crc = crc16(blob)
    blob[10] = crc & 0xFF
    blob[11] = (crc >> 8) & 0xFF
    return bytes(blob)

def flash_image(payload_bytes):
    image = bytearray(b"\xFF" * max(0x1000 + len(payload_bytes), 0x1000))
    image[:len(boot)] = boot
    image[0x1000:0x1000 + len(payload_bytes)] = payload_bytes
    return bytes(image)

halt = bytes([0xF3, 0x76])
short = header(halt, 32)
cross = bytearray(header(halt, 0xE004))
cross[0xE000:0xE004] = b"MARK"
cross[10] = 0
cross[11] = 0
crc = crc16(cross)
cross[10] = crc & 0xFF
cross[11] = (crc >> 8) & 0xFF
cross = bytes(cross)
bad_cross = bytearray(cross)
bad_cross[0xE000] ^= 0xFF
prog = bytearray(header(b"\x5A" * 20, 256))
for i in range(32, 256):
    prog[i] = (i * 3) & 0xFF
prog[10] = 0
prog[11] = 0
crc = crc16(prog)
prog[10] = crc & 0xFF
prog[11] = (crc >> 8) & 0xFF
prog = bytes(prog)

(build / "short.bin").write_bytes(flash_image(short))
(build / "cross.bin").write_bytes(flash_image(cross))
(build / "badcross.bin").write_bytes(flash_image(bad_cross))
(build / "prog.bin").write_bytes(prog)
(build / "bare.bin").write_bytes(boot + b"\xFF" * (0x1000 - len(boot)))

def run(name, image, end, counter, mode="boot", key="", payload="", pc="",
        extra=None):
    out = proof / f"{name}.txt"
    err = proof / f"{name}.err"
    banner = proof / f"{name}.banner"
    env = os.environ.copy()
    env["MK_BOOT_IMAGE"] = str(image)
    env["MK_BOOT_PROOF"] = str(out)
    env["MK_BOOT_MODE"] = mode
    env["MK_BOOT_KEY"] = key
    env["MK_BOOT_PAYLOAD"] = str(payload) if payload else ""
    if extra:
        env.update(extra)
    cmd = [str(ticks), "-mz180", "-b", "lua", "-lua", str(model),
           "-end", end, "-no-cycles", "-counter", str(counter)]
    if pc:
        cmd.extend(["-pc", pc])
    cmd.append(str(build / "bootrom_code_boot.bin"))
    result = subprocess.run(cmd, env=env, stdout=banner.open("w"), stderr=err.open("w"))
    text_err = err.read_text(errors="replace") + f"\nticks_exit={result.returncode}\n"
    err.write_text(text_err)
    fields = {}
    if out.exists():
        for line in out.read_text().splitlines():
            if "=" in line:
                key_name, value = line.split("=", 1)
                fields[key_name] = value
    return fields, text_err

def clean(fields, err, name):
    need("counter limit" not in err, name + " counter:\n" + err)
    need("ticks_exit=0" in err, name + " exit:\n" + err)
    return fields

burn_fail = f"{syms['burn_stop']:04X}"
fields, err = run("boot", build / "short.bin", "100D", 80000000)
fields = clean(fields, err, "boot")
cycles = int(fields.get("CYCLES", "0"))
need(1000 <= cycles <= 5000000, f"boot cycles {cycles}")
need(fields.get("ERASES") == "0", "boot erased")
need(fields.get("SAW_C") == "0", "boot sent C")
need(fields.get("SAW_RAM") == "0", "boot ran from SRAM")

native_err = proof / "native.err"
native_banner = proof / "native.banner"
result = subprocess.run(
    [str(ticks), "-mz180", "-end", "100D", "-no-cycles", "-counter", "80000000",
     str(build / "short.bin")],
    stdout=native_banner.open("w"), stderr=native_err.open("w"))
native_text = native_err.read_text(errors="replace")
need(result.returncode == 0 and "counter limit" not in native_text, "native boot\n" + native_text)

fields, err = run("nomagic", build / "bare.bin", burn_fail, 80000000)
fields = clean(fields, err, "nomagic")
need(fields.get("SAW_C") == "0", "nomagic entered the burner")
need(fields.get("SAW_RAM") == "0", "nomagic ran from SRAM")
need(fields.get("ERASES") == "0", "nomagic erased")

bad = bytearray(flash_image(short))
bad[0x1010] ^= 0xFF
(build / "badcrc.bin").write_bytes(bad)
fields, err = run("badcrc", build / "badcrc.bin", burn_fail, 80000000)
fields = clean(fields, err, "badcrc")
need(fields.get("SAW_C") == "0", "badcrc entered the burner")
need(fields.get("SAW_RAM") == "0", "badcrc ran from SRAM")
need(fields.get("ERASES") == "0", "badcrc erased")

def tx_text(fields):
    return bytes.fromhex(fields.get("TX", "")).decode("latin-1")

fields, err = run("flash", build / "short.bin", "100D", 20000000, mode="can", pc="0003")
fields = clean(fields, err, "flash")
need(int(fields.get("SAW_C", "0")) >= 1, "flash entry did not receive")
need(fields.get("ERASES") == "0", "flash entry erased")
need(fields.get("PROGRAMS") == "0", "flash entry programmed")
need("flash: transfer cancelled" in tx_text(fields), "cancel message missing")

fields, err = run("broken", build / "short.bin", "100D", 40000000, mode="bad", pc="0003")
fields = clean(fields, err, "broken")
need(fields.get("ERASES") == "0", "broken transfer erased")
need(fields.get("PROGRAMS") == "0", "broken transfer programmed")
need("flash: transfer cancelled" in tx_text(fields), "broken message missing")

fields, err = run("nosender", build / "short.bin", "100D", 80000000,
                  mode="quiet", pc="0003")
fields = clean(fields, err, "nosender")
need(fields.get("ERASES") == "0", "no-image erased")
need(fields.get("PROGRAMS") == "0", "no-image programmed")
need(fields.get("SAW_C") == "8", f"no-image C count {fields.get('SAW_C')}")
need("flash: no image" in tx_text(fields), "no-image message missing")

fields, err = run("idbad", build / "short.bin", "100D", 80000000,
                  mode="can", pc="0003",
                  extra={"MK_BOOT_ID_M": "00", "MK_BOOT_ID_D": "00"})
fields = clean(fields, err, "idbad")
need(fields.get("ERASES") == "0", "wrong id erased")
need(fields.get("PROGRAMS") == "0", "wrong id programmed")
need(fields.get("SAW_C") == "0", "wrong id entered receive")
need("flash: id 0000, expected BFB7" in tx_text(fields), "id message missing")

fields, err = run("retry", build / "short.bin", "0", 80000000,
                  mode="xmodem", pc="0003", payload=build / "prog.bin",
                  extra={"MK_BOOT_FAIL_PROG": "1005"})
fields = clean(fields, err, "retry")
need("flash: program at 0x01005" in tx_text(fields), "retry address missing")
need("resend or reset" in tx_text(fields), "retry text missing")
need(fields.get("FLASH256", "") == prog[:256].hex().upper(),
     "retry image differs")
need(fields.get("ERASES") == "2", f"retry erases {fields.get('ERASES')}")
need(fields.get("BAD_PROG") == "0", "retry programmed outside the payload")
need(fields.get("SECTOR0_DIFF") == "0", "retry changed sector 0")
need(fields.get("SAW_RAM") == "1", "retry did not run from SRAM")

large = bytearray(128)
large[0:3] = bytes([0xC3, 0x0C, 0x10])
large[3:7] = b"SCB1"
large[7] = 0x00
large[8] = 0xF0
large[9] = 0x07
(build / "large.bin").write_bytes(bytes(large))
fields, err = run("large", build / "short.bin", "100D", 80000000,
                  mode="xmodem", pc="0003", payload=build / "large.bin")
fields = clean(fields, err, "large")
need(fields.get("ERASES") == "0", "large image erased")
need(fields.get("PROGRAMS") == "0", "large image programmed")
need("flash: image check failed" in tx_text(fields), "large message missing")

fields, err = run("xmodem", build / "short.bin", "0", 80000000,
                  mode="xmodem", pc="0003", payload=build / "prog.bin")
fields = clean(fields, err, "xmodem")
need(fields.get("SNAP", "") == prog[:256].hex().upper(), "image was not in RAM before erase")
need(fields.get("FLASH256", "") == prog[:256].hex().upper(), "programmed bytes differ")
need(fields.get("ERASE_AT") == "01000", f"erase set {fields.get('ERASE_AT')}")
need(fields.get("BAD_PROG") == "0", "program outside the payload")
need(fields.get("SECTOR0_DIFF") == "0", "sector 0 changed")
need(fields.get("SECTOR0_ERASE") == "0", "sector 0 erase")
need(fields.get("HIGH_ERASE") == "0", "high erase")
need(fields.get("SAW_RAM") == "1", "burn did not run from SRAM")
need(fields.get("PROG_LO") == "01000", f"prog lo {fields.get('PROG_LO')}")
need(int(fields.get("PROG_HI", "0"), 16) < 0x1100, "program passed the image")
need(int(fields.get("PROG_HI", "0"), 16) < 0x80000, "program reached SRAM")

fields, err = run("hole", build / "cross.bin", "100D", 200000000)
fields = clean(fields, err, "hole")
need(fields.get("ERASES") == "0", "hole erased")

fields, err = run("holebad", build / "badcross.bin", burn_fail, 200000000)
fields = clean(fields, err, "holebad")
need(fields.get("SAW_C") == "0", "bad hole entered the burner")
need(fields.get("SAW_RAM") == "0", "bad hole ran from SRAM")
need(fields.get("ERASES") == "0", "bad hole erased")

fields, err = run("socket", build / "socket.bin", "1005", 250000000)
fields = clean(fields, err, "socket")
need("3E" in fields.get("TX", ""), "shell prompt missing")
need(fields.get("COMMON", "") == kernel.hex().upper(), "kernel was not copied")
need(fields.get("SHELL", "") == shell[:8].hex().upper(), "shell was not copied")
need(fields.get("BANK90") == "00" and fields.get("BANKF0") == "00", "client bank written")
need(fields.get("ERASES") == "0", "socket boot erased")

if fail:
    print("FAIL")
    for item in fail:
        print(item)
    sys.exit(1)
print("boot rom stub PASS")
print(f"boot_end=0x{syms['boot_end']:04X}")
print(f"boot_cycles={cycles}")
print(f"socket={len(socket)}")
PY

# Shipped cold boot. The pack is a proof file, not the seated socket.
make -C "$REPO/src/kernel" product
rm -f "$PROOF"/planload.bin "$PROOF"/planload_*.bin "$PROOF"/planload.map \
    "$PROOF"/asm-plan.err "$PROOF"/plan.bin "$PROOF"/plan-low.bin
( cd "$ROOT" && z88dk-z80asm -mz180 -b -m -s -I. -O"$PROOF" planload.asm ) \
    2>"$PROOF/asm-plan.err"
if [ -s "$PROOF/asm-plan.err" ]; then
    echo "planload assembler warnings or errors:" >&2
    cat "$PROOF/asm-plan.err" >&2
    exit 1
fi
python3 "$REPO/tools/pack_plan.py" \
    --boot "$BUILD/bootrom_code_boot.bin" \
    --payload "$PROOF/planload_code_payload.bin" \
    --payload-map "$PROOF/planload.map" \
    --product "$REPO/build/images/product/system-raw.bin" \
    --product-map "$REPO/build/images/product/system.map" \
    --cpm "$REPO/build/images/product/system-raw.bin" \
    --out "$PROOF/plan.bin"
python3 "$REPO/tools/stitch_sector0.py" "$PROOF/plan.bin" \
    "$BUILD/bootrom_code_boot.bin"
dd if="$PROOF/plan.bin" of="$PROOF/plan-low.bin" bs=65536 count=1 status=none

dd if=/dev/zero of="$PROOF/fat.bin" bs=512 count=2 status=none
set +e
MK_PRODUCT_SHELL=1 \
MK_PLAN_IMAGE="$PROOF/plan.bin" \
MK_DRIVES_CONSOLES_PROOF="$PROOF/plan-host-io.txt" \
MK_DRIVES_CONSOLES_FAT="$PROOF/fat.bin" \
    "$TICKS" -mz180 -x "$REPO/build/images/product/system.map" -end proof_done \
    -int 128 -lua "$REPO/tests/models/storage-system.lua" \
    -counter 120000000 "$PROOF/plan-low.bin" \
    >"$PROOF/plan-banner.txt" 2>"$PROOF/plan-ticks.err"
rc=$?
set -e
echo "ticks_exit=$rc" >>"$PROOF/plan-ticks.err"

python3 - "$PROOF/plan-banner.txt" "$PROOF/plan-ticks.err" << 'PY'
import pathlib, sys
text = pathlib.Path(sys.argv[1]).read_text(errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(errors="replace")
fail = []
for needle in ("SC131 yash", "Bank 0 refused"):
    if needle not in text:
        fail.append(f"missing {needle!r}")
if "FAIL" in text:
    fail.append("nu_fail text in the banner")
if fail:
    print(text[-4000:])
    print(err[-2000:])
    print("\n".join(fail))
    raise SystemExit(1)
print("plan boot PASS")
PY
echo PASS
