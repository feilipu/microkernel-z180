# PRT0 tick and scheduler. z88dk-z80asm only: no CRT, no earlier image.
# The binary is written outside the worktree.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-restructure
export PROOF_ROOT
BUILD := $(PROOF_ROOT)/tick-scheduler/build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)tick.asm $(HERE)z180.inc
	mkdir -p $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -O$(BUILD) proof.asm )

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
