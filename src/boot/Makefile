# src/boot/Makefile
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
# Flash-to-RAM bank loader. Sector 0 is built by src/kernel/Makefile.
# z88dk-z80asm only: the stock +scz180 preamble is not linked.

Z80ASM := z88dk-z80asm
Z88DK ?= $(error Set Z88DK to a checkout of https://github.com/z88dk/z88dk)
Z88DK_LIB = $(Z88DK)/lib
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../..)
BUILD_ROOT ?= $(REPO)/build
LOADER_BUILD := $(BUILD_ROOT)/images/boot-loader

.PHONY: all loader clean check

all: loader

loader: $(LOADER_BUILD)/loader.bin

$(LOADER_BUILD)/page0.inc $(LOADER_BUILD)/asci_ca1.inc: $(REPO)/tools/adapt/bank_loader.py
	mkdir -p $(LOADER_BUILD)
	python3 $(REPO)/tools/adapt/bank_loader.py $(LOADER_BUILD)

$(LOADER_BUILD)/loader.bin: $(HERE)loader.asm $(HERE)z180.inc $(LOADER_BUILD)/page0.inc $(LOADER_BUILD)/asci_ca1.inc \
		$(REPO)/tools/section_image.py
	mkdir -p $(LOADER_BUILD)
	rm -f $(LOADER_BUILD)/loader.bin $(LOADER_BUILD)/loader_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(LOADER_BUILD) -I$(Z88DK_LIB) -O$(LOADER_BUILD) loader.asm )
	python3 $(REPO)/tools/section_image.py --build $(LOADER_BUILD) --stem loader --length 0 \
		--at code_bank0=0 --at code_common=0xF000

check: all
	$(REPO)/tests/boot/loader/check.sh

clean:
	rm -rf $(LOADER_BUILD)
