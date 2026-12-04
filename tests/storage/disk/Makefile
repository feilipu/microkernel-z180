# Disk server and mini-FAT. z88dk-z80asm links the published classic
# minifat and the SCZ180 CSI/O sources. The +scz180 CRT is not linked.
# ASCI is still adapted. See docs/upstream/z88dk-additions.md.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/storage-disk
PROOF_ROOT ?= $(BUILD_ROOT)/proofs

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)image/proof.asm $(HERE)image/nucleus.asm $(HERE)image/z180.inc \
		$(HERE)image/disk.asm $(HERE)image/client.asm $(HERE)image/ramdisk.asm \
		$(HERE)image/sdtime.asm $(HERE)image/sdconst.inc \
		$(REPO)/tools/adapt/disk_filesystem.py $(REPO)/tests/fixtures/mkfat_disk.py \
		$(REPO)/tools/z88dk_link.py $(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	python3 $(REPO)/tools/adapt/disk_filesystem.py $(BUILD)
	python3 $(REPO)/tools/z88dk_link.py --set disk --here $(HERE)image --build $(BUILD) --ceiling 0xF000

check: all
	$(HERE)check.sh

clean:
	rm -rf $(BUILD)
