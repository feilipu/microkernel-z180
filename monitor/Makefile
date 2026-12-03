# SC131 shell. z88dk-z80asm only. The stock +scz180 CRT is not linked.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := $(HERE)build

.PHONY: all clean check rom

all: $(BUILD)/monitor.bin

$(BUILD)/monitor.bin: $(HERE)monitor.asm $(HERE)disk.asm $(HERE)fatfile.asm \
		$(HERE)ccpimage.asm $(HERE)zcc_opt.def \
		$(HERE)z180.inc $(HERE)../startup/z180.inc $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/monitor.bin $(BUILD)/monitor_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I../startup -Obuild monitor.asm )
	python3 $(HERE)../mk/section_image.py --build $(BUILD) --stem monitor --length 65536 \
		--at code_boot=0 --before code_boot=0xE000 \
		--at rodata_lib=0xE000 --before rodata_lib=0xF000 \
		--at code_common=0xF000 \
		--at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

check:
	$(HERE)host/check.sh

rom: $(BUILD)/monitor.bin
	python3 $(HERE)host/pack.py $(BUILD)/monitor.bin

clean:
	rm -rf $(BUILD)
