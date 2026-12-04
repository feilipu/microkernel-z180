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
# Shipped boot chain: flash smoke test and flash-to-RAM bank loader.
# z88dk-z80asm only: the stock +scz180 preamble is not linked.

Z80ASM := z88dk-z80asm
Z88DK := /home/phillip/src/z88dk
Z88DK_LIB := $(Z88DK)/lib
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../..)
BUILD_ROOT ?= $(REPO)/build
SMOKE_BUILD := $(BUILD_ROOT)/images/boot-smoke
LOADER_BUILD := $(BUILD_ROOT)/images/boot-loader

# Same list as tests/boot/smoke/check.sh. +scz180 config selects the Z180 multiply.
MATH := \
	$(Z88DK)/libsrc/math/integer/l_mulu_32_32x32.asm \
	$(Z88DK)/libsrc/math/integer/z180/l_z180_mulu_32_32x32.asm \
	$(Z88DK)/libsrc/math/integer/z180/l_z180_mulu_32_16x16.asm \
	$(Z88DK)/libsrc/math/integer/l_divu_32_32x32.asm \
	$(Z88DK)/libsrc/math/integer/small/l_small_divu_32_32x32.asm \
	$(Z88DK)/libsrc/math/integer/l_divu_32_32x16.asm \
	$(Z88DK)/libsrc/math/integer/small/l_small_divu_32_32x16.asm \
	$(Z88DK)/libsrc/l/util/5-z80/long/l_lsr_dehl.asm \
	$(Z88DK)/libsrc/l/util/5-z80/long/small/l_small_lsr_dehl.asm \
	$(Z88DK)/libsrc/error/z80/error_divide_by_zero_mc.asm \
	$(Z88DK)/libsrc/error/z80/error_edom_mc.asm \
	$(Z88DK)/libsrc/error/z80/errno_mc.asm \
	$(Z88DK)/libsrc/error/z80/error_mc.asm \
	$(Z88DK)/libsrc/error/z80/_errno.asm \
	$(Z88DK)/libsrc/error/z80/error_lznc.asm \
	$(Z88DK)/libsrc/error/z80/error_znc.asm

.PHONY: all smoke loader clean check

all: smoke loader

smoke: $(SMOKE_BUILD)/smoke.bin

loader: $(LOADER_BUILD)/loader.bin

$(SMOKE_BUILD)/smoke.bin: $(HERE)smoke.asm $(HERE)z180.inc $(REPO)/tools/section_image.py
	mkdir -p $(SMOKE_BUILD)
	rm -f $(SMOKE_BUILD)/smoke.bin $(SMOKE_BUILD)/smoke_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(Z88DK)/libsrc/target/scz180/obj -O$(SMOKE_BUILD) smoke.asm $(MATH) )
	python3 $(REPO)/tools/section_image.py --build $(SMOKE_BUILD) --stem smoke --length 65536 \
		--at code_boot=0 --before code_boot=0xEFFF \
		--at bss_common=0xF000 \
		--at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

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
	$(REPO)/tests/boot/smoke/check.sh
	$(REPO)/tests/boot/loader/check.sh

clean:
	rm -rf $(SMOKE_BUILD) $(LOADER_BUILD)
