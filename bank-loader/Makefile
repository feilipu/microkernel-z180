# Bank loader. z88dk-z80asm. The stock +scz180 preamble is not
# linked (it writes CBAR 0xE0). Page zero and ASCI0 are the z88dk sources.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := $(HERE)build
Z88DK_LIB := /home/phillip/src/z88dk/lib

.PHONY: all clean check

all: $(BUILD)/loader.bin

$(BUILD)/page0.inc $(BUILD)/asci_ca1.inc: $(HERE)host/z88dk_adapt.py
	mkdir -p $(BUILD)
	python3 $(HERE)host/z88dk_adapt.py $(BUILD)

$(BUILD)/loader.bin: $(HERE)loader.asm $(HERE)../startup/z180.inc $(BUILD)/page0.inc $(BUILD)/asci_ca1.inc \
		$(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/loader.bin $(BUILD)/loader_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I../startup -I$(Z88DK_LIB) -Obuild loader.asm )
	python3 $(HERE)../mk/section_image.py --build $(BUILD) --stem loader --length 0 \
		--at code_bank0=0 --at code_common=0xF000

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
