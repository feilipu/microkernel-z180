# tests/io/personality/Makefile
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
# CP/M console personality. z88dk-z80asm only: no CRT, no earlier image.
# bank.inc is generated from the stub length so the 611-byte block ends
# at 0xF000. It is not a source file.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/io-personality
PROOF_ROOT ?= $(BUILD_ROOT)/proofs

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)image/proof.asm $(HERE)image/nucleus.asm $(HERE)image/z180.inc \
		$(HERE)image/bdos.asm $(HERE)image/wboot.asm $(HERE)image/size.asm $(HERE)image/page0.asm \
		$(REPO)/tools/adapt/cpm_personality.py $(REPO)/tools/bank_org.py \
		$(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	python3 $(REPO)/tools/adapt/cpm_personality.py $(BUILD)
	rm -f $(BUILD)/size.bin $(BUILD)/size_*.bin
	( cd $(HERE)image && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(REPO)/tools/bank_org.py --profile cpm $(BUILD)/size.map $(BUILD)/bank.inc
	rm -f $(BUILD)/proof.bin $(BUILD)/proof_*.bin
	( cd $(HERE)image && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) proof.asm )
	CCP=$$(sed -n 's/^defc CCP_ORG = //p' $(BUILD)/bank.inc); \
	python3 $(REPO)/tools/section_image.py --build $(BUILD) --stem proof --length 65536 \
		--at code_reset=0 --before code_reset=0x100 \
		--at code_user=0x100 --tail code_user=0x101 \
		--at data_user=0x200 --before data_user=0x300 \
		--at code_task=0x300 --before code_task=$$CCP \
		--at code_bdos=$$CCP --tail code_bdos=0xF000 \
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
