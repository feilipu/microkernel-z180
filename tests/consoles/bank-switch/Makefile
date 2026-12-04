# tests/consoles/bank-switch/Makefile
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
# Console bank-switch, per-bank drives, and one-bank relog.
# z88dk-z80asm links the published classic minifat. The adapt and
# bank-org scripts are in tools/.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/consoles-bank-switch
PROOF_ROOT ?= $(BUILD_ROOT)/proofs
ADAPT := $(REPO)/tools/adapt/drives_consoles.py
ORG := $(REPO)/tools/bank_org.py

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)image/proof.asm $(HERE)image/nucleus.asm $(HERE)image/z180.inc \
		$(HERE)image/disk.asm $(HERE)image/bdos.asm $(HERE)image/tasks.asm $(HERE)image/policy.asm \
		$(HERE)image/ramdisk.asm $(HERE)image/size.asm $(HERE)image/page0.asm \
		$(ADAPT) $(REPO)/tools/rx_order.py $(REPO)/tests/fixtures/mkfat_bank_switch.py $(ORG) \
		$(REPO)/tools/z88dk_link.py $(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	python3 $(ADAPT) $(BUILD)
	python3 $(REPO)/tools/rx_order.py $(BUILD)
	( cd $(HERE)image && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(ORG) --profile system $(BUILD)/size.map $(BUILD)/bank.inc
	python3 $(REPO)/tools/z88dk_link.py --set drives --here $(HERE)image --build $(BUILD) \
		--ceiling-file $(BUILD)/bank.inc --ceiling-minus 0x800

check: all
	$(HERE)check.sh

clean:
	rm -rf $(BUILD)
