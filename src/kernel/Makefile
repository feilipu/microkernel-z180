# Shipped system image: kernel nucleus, CP/M bank client, and disk server.
# z88dk-z80asm links the published classic minifat. The +scz180 CRT is not
# linked. ASCI is adapted. See docs/upstream/z88dk-additions.md.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/system
CPM := $(REPO)/src/cpm
DISK := $(REPO)/src/disk

.PHONY: all clean check

all: $(BUILD)/system.bin

$(BUILD)/system.bin: $(HERE)system.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(DISK)/disk.asm $(DISK)/ramdisk.asm \
		$(CPM)/bdos.asm $(CPM)/tasks.asm $(CPM)/spawn.asm \
		$(CPM)/size.asm $(CPM)/page0.asm \
		$(REPO)/tools/adapt/drives_consoles.py $(REPO)/tests/fixtures/mkfat_system.py \
		$(REPO)/tools/bank_org.py $(REPO)/tools/z88dk_link.py $(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	python3 $(REPO)/tools/adapt/drives_consoles.py $(BUILD)
	( cd $(CPM) && $(Z80ASM) -mz180 -b -m -s -I. -I$(HERE) -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(REPO)/tools/bank_org.py --profile system $(BUILD)/size.map $(BUILD)/bank.inc
	python3 $(REPO)/tools/z88dk_link.py --set drives --here $(HERE) --build $(BUILD) \
		--stem system -I$(CPM) -I$(DISK) \
		--ceiling-file $(BUILD)/bank.inc --ceiling-minus 0x800

check: all
	$(REPO)/tests/storage/system/check.sh

clean:
	rm -rf $(BUILD)
