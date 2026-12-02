# Console bank-switch, per-bank drives, and one-bank relog.
# z88dk-z80asm links the published classic minifat. The adapt and
# bank-org scripts are the drives-consoles copies.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-bank-switch
export PROOF_ROOT
BUILD := $(PROOF_ROOT)/bank-switch/build
ADAPT := $(HERE)../drives-consoles/host/z88dk_adapt.py
ORG := $(HERE)../drives-consoles/host/bank_org.py

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(HERE)disk.asm $(HERE)bdos.asm $(HERE)tasks.asm $(HERE)policy.asm \
		$(HERE)ramdisk.asm $(HERE)size.asm $(HERE)page0.asm \
		$(ADAPT) $(HERE)host/rx_order.py $(HERE)host/mkfat.py $(ORG) \
		$(HERE)../mk/z88dk_link.py $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	python3 $(ADAPT) $(BUILD)
	python3 $(HERE)host/rx_order.py $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(ORG) $(BUILD)/size.map $(BUILD)/bank.inc
	python3 $(HERE)../mk/z88dk_link.py --set drives --here $(HERE) --build $(BUILD) \
		--ceiling-file $(BUILD)/bank.inc --ceiling-minus 0x800

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
