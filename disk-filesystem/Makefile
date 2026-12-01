# Disk server and mini-FAT. z88dk-z80asm only: no CRT, no earlier image.
# Adapted fragments, the FAT image, and the binary are written outside
# the worktree. Mini-FAT and the CSI/O routines are generated in.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := /home/phillip/firstmate/data/mk-restructure/disk-filesystem/build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(HERE)disk.asm $(HERE)client.asm $(HERE)ramdisk.asm \
		$(HERE)sdtime.asm $(HERE)host/z88dk_adapt.py $(HERE)host/mkfat.py
	mkdir -p $(BUILD)
	python3 $(HERE)host/z88dk_adapt.py $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) proof.asm )

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
