# Kernel-mode interrupt entry. z88dk-z80asm only: no CRT, no earlier image.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/kernel-interrupt
PROOF_ROOT ?= $(BUILD_ROOT)/proofs

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)image/proof.asm $(HERE)image/entry.asm \
		$(HERE)image/z180.inc $(REPO)/tools/section_image.py
	mkdir -p $(BUILD)
	rm -f $(BUILD)/proof.bin $(BUILD)/proof_*.bin
	( cd $(HERE)image && $(Z80ASM) -mz180 -b -m -s -I. -O$(BUILD) proof.asm )
	python3 $(REPO)/tools/section_image.py --build $(BUILD) --stem proof --length 65536 \
		--at code_reset=0 --before code_reset=0x200 \
		--at bss_bank0=0x200 --tail bss_bank0=0x204 \
		--at code_common=0xF000 --before code_common=0xFF5C \
		--at data_canary=0xFF5D --tail data_canary=0xFF5E \
		--at code_vectors=0xFFE0 --tail code_vectors=0x10000

check: all
	$(HERE)check.sh

clean:
	rm -rf $(BUILD)
