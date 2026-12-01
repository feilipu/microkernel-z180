# Disk server and mini-FAT. z88dk-z80asm links the published classic
# minifat and the SCZ180 CSI/O sources. The +scz180 CRT is not linked.
# ASCI is still adapted. See docs/z88dk-additions.md.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-restructure
export PROOF_ROOT
BUILD := $(PROOF_ROOT)/disk-filesystem/build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(HERE)disk.asm $(HERE)client.asm $(HERE)ramdisk.asm \
		$(HERE)sdtime.asm $(HERE)sdconst.inc \
		$(HERE)host/z88dk_adapt.py $(HERE)host/mkfat.py \
		$(HERE)../mk/z88dk_link.py $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	python3 $(HERE)host/z88dk_adapt.py $(BUILD)
	python3 $(HERE)../mk/z88dk_link.py --set disk --here $(HERE) --build $(BUILD) --ceiling 0xF000

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
