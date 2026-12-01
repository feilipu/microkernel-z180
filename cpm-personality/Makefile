# CP/M console personality. z88dk-z80asm only: no CRT, no earlier image.
# Adapted fragments and the binary are written outside the worktree.
# bank.inc is generated from the stub length so the 611-byte block ends
# at 0xF000. It is not a source file.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-restructure
export PROOF_ROOT
BUILD := $(PROOF_ROOT)/cpm-personality/build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(HERE)bdos.asm $(HERE)wboot.asm $(HERE)size.asm \
		$(HERE)host/z88dk_adapt.py $(HERE)host/bank_org.py
	mkdir -p $(BUILD)
	python3 $(HERE)host/z88dk_adapt.py $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(HERE)host/bank_org.py $(BUILD)/size.map $(BUILD)/bank.inc
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) proof.asm )

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
