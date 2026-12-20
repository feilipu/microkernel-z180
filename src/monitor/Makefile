# src/monitor/Makefile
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
# SC131 shell. z88dk-z80asm only. The stock +scz180 CRT is not linked.

Z80ASM := z88dk-z80asm
# Reference checkout of CPM-IDE (CP/M 2.2 CCP source). Override for a
# different layout: make CPM_IDE=/path/to/CPM-IDE. Same pattern as Z88DK.
CPM_IDE ?= /home/phillip/src/CPM-IDE
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/monitor

.PHONY: all clean check rom

all: $(BUILD)/monitor.bin

$(BUILD)/monitor.bin: $(HERE)monitor.asm $(HERE)disk.asm $(HERE)fatfile.asm \
		$(HERE)flash.asm $(HERE)ccpimage.asm $(HERE)bdosdisk.asm $(HERE)zcc_opt.def \
		$(HERE)z180.inc $(REPO)/src/boot/z180.inc $(REPO)/tools/section_image.py \
		$(REPO)/tools/require_build.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/monitor.bin $(BUILD)/monitor_*.bin
	python3 $(REPO)/tools/require_build.py --cpm-ide $(CPM_IDE) \
		--shadow $(HERE)cpm22ccp.asm
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I../boot -I$(CPM_IDE)/common -O$(BUILD) monitor.asm )
	python3 $(REPO)/tools/section_image.py --build $(BUILD) --stem monitor --length 65536 \
		--at code_boot=0 --before code_boot=0x1000 \
		--at code_shell=0x1000 --before code_shell=0xE000 \
		--at rodata_lib=0xE000 --before rodata_lib=0xF000 \
		--at code_common=0xF000 \
		--at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

check:
	$(REPO)/tests/shell/monitor/check.sh

rom: $(BUILD)/monitor.bin
	python3 $(HERE)pack.py $(BUILD)/monitor.bin

clean:
	rm -rf $(BUILD)
