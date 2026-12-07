# src/kernel/Makefile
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
# Shipped system image: kernel nucleus, CP/M bank client, and disk server.
# z88dk-z80asm links the published classic minifat. The +scz180 CRT is not
# linked. ASCI is adapted. See docs/upstream/z88dk-additions.md.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/system
CPM := $(REPO)/src/cpm
DISK := $(REPO)/src/disk

.PHONY: all clean check

all: $(BUILD)/system.bin

$(BUILD)/system.bin: $(HERE)system.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(DISK)/disk.asm $(DISK)/ramdisk.asm \
		$(CPM)/bdos.asm $(CPM)/tasks.asm $(CPM)/spawn.asm \
		$(CPM)/size.asm $(CPM)/page0.asm \
		$(REPO)/tools/adapt/drives_consoles.py $(REPO)/tools/rx_order.py \
		$(REPO)/tools/tx_nest.py \
		$(REPO)/tests/fixtures/mkfat_system.py \
		$(REPO)/tools/bank_org.py $(REPO)/tools/z88dk_link.py $(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	python3 $(REPO)/tools/adapt/drives_consoles.py $(BUILD)
	python3 $(REPO)/tools/rx_order.py $(BUILD)
	python3 $(REPO)/tools/tx_nest.py $(BUILD)
	( cd $(CPM) && $(Z80ASM) -mz180 -b -m -s -I. -I$(HERE) -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(REPO)/tools/bank_org.py --profile system $(BUILD)/size.map $(BUILD)/bank.inc
	printf 'defc HOST_BUILD = 1\n' > $(BUILD)/host.inc
	python3 $(REPO)/tools/z88dk_link.py --set drives --here $(HERE) --build $(BUILD) \
		--stem system -I$(CPM) -I$(DISK) \
		--ceiling-file $(BUILD)/bank.inc --ceiling-minus 0x800 \
		--common-head 0xF000 --ring-base 0xC000

check: all
	$(REPO)/tests/storage/system/check.sh

clean:
	rm -rf $(BUILD)
