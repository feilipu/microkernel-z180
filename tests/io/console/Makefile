# tests/io/console/Makefile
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
# Blocking console and syscall. z88dk-z80asm only: no CRT, no earlier image.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/io-console
PROOF_ROOT ?= $(BUILD_ROOT)/proofs

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)image/proof.asm $(HERE)image/nucleus.asm \
		$(HERE)image/z180.inc $(REPO)/tools/adapt/console_io.py \
		$(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	python3 $(REPO)/tools/adapt/console_io.py $(BUILD)
	rm -f $(BUILD)/proof.bin $(BUILD)/proof_*.bin
	( cd $(HERE)image && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) proof.asm )
	python3 $(REPO)/tools/section_image.py --build $(BUILD) --stem proof --length 65536 \
		--at code_reset=0 --before code_reset=0x300 \
		--at bss_bank0=0x300 --tail bss_bank0=0x436 \
		--at data_asci0_rx=0xF000 --tail data_asci0_rx=0xF100 \
		--at data_asci0_tx=0xF100 --tail data_asci0_tx=0xF180 \
		--at data_asci1_rx=0xF200 --tail data_asci1_rx=0xF300 \
		--at data_asci1_tx=0xF300 --tail data_asci1_tx=0xF380 \
		--at code_common=0xF380 --before code_common=0xFF5D \
		--at data_canary=0xFF5D --tail data_canary=0xFF5E \
		--at code_vectors=0xFFE0 --tail code_vectors=0x10000

check: all
	$(HERE)check.sh

clean:
	rm -rf $(BUILD)
