# Startup smoke image. z88dk-z80asm only: the +scz180 CRT is not linked.

Z80ASM := z88dk-z80asm
Z88DK := /home/phillip/src/z88dk
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := $(HERE)build
# Same list as host/check.sh. +scz180 config selects the Z180 multiply.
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

.PHONY: all clean check

all: $(BUILD)/smoke.bin

$(BUILD)/smoke.bin: $(HERE)smoke.asm $(HERE)z180.inc $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/smoke.bin $(BUILD)/smoke_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(Z88DK)/libsrc/target/scz180/obj -Obuild smoke.asm $(MATH) )
	python3 $(HERE)../mk/section_image.py --build $(BUILD) --stem smoke --length 65536 \
		--at code_boot=0 --before code_boot=0xEFFF \
		--at bss_common=0xF000 \
		--at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
