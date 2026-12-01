# BDOS drives and a second console. z88dk-z80asm links the published
# classic minifat. The +scz180 CRT is not linked. ASCI is still adapted.
# See docs/z88dk-additions.md.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-restructure
export PROOF_ROOT
BUILD := $(PROOF_ROOT)/drives-consoles/build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(HERE)disk.asm $(HERE)bdos.asm $(HERE)tasks.asm $(HERE)spawn.asm \
		$(HERE)ramdisk.asm $(HERE)size.asm $(HERE)page0.asm \
		$(HERE)host/z88dk_adapt.py $(HERE)host/mkfat.py $(HERE)host/bank_org.py \
		$(HERE)../mk/z88dk_link.py $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	python3 $(HERE)host/z88dk_adapt.py $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(HERE)host/bank_org.py $(BUILD)/size.map $(BUILD)/bank.inc
	python3 $(HERE)../mk/z88dk_link.py --set drives --here $(HERE) --build $(BUILD) \
		--ceiling-file $(BUILD)/bank.inc --ceiling-minus 0x800

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
