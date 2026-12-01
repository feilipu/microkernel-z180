# PRT0 tick and scheduler. z88dk-z80asm only: no CRT, no earlier image.
# The binary is written outside the worktree.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-restructure
export PROOF_ROOT
BUILD := $(PROOF_ROOT)/tick-scheduler/build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)tick.asm $(HERE)z180.inc $(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/proof.bin $(BUILD)/proof_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -O$(BUILD) proof.asm )
	python3 $(HERE)../mk/section_image.py --build $(BUILD) --stem proof --length 65536 \
		--at code_reset=0 --before code_reset=0x300 \
		--at bss_bank0=0x300 --tail bss_bank0=0x430 \
		--at code_common=0xF000 --before code_common=0xFF5D \
		--at data_canary=0xFF5D --tail data_canary=0xFF5E \
		--at code_vectors=0xFFE0 --tail code_vectors=0x10000

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
