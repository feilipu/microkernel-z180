# Startup smoke image. z88dk-z80asm only: the +scz180 CRT is not linked.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := $(HERE)build

.PHONY: all clean check

all: $(BUILD)/smoke.bin

$(BUILD)/smoke.bin: $(HERE)smoke.asm $(HERE)z180.inc $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/smoke.bin $(BUILD)/smoke_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -Obuild smoke.asm )
	python3 $(HERE)../mk/section_image.py --build $(BUILD) --stem smoke --length 65536 \
		--at code_boot=0 --before code_boot=0xEFFF \
		--at bss_common=0xF000 \
		--at code_vectors=0xFFE0 --tail code_vectors=0xFFF2

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
