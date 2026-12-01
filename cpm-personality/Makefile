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
		$(HERE)bdos.asm $(HERE)wboot.asm $(HERE)size.asm $(HERE)page0.asm \
		$(HERE)host/z88dk_adapt.py $(HERE)host/bank_org.py \
		$(HERE)../mk/section_image.py
	mkdir -p $(BUILD)
	python3 $(HERE)host/z88dk_adapt.py $(BUILD)
	rm -f $(BUILD)/size.bin $(BUILD)/size_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(HERE)host/bank_org.py $(BUILD)/size.map $(BUILD)/bank.inc
	rm -f $(BUILD)/proof.bin $(BUILD)/proof_*.bin
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -I$(BUILD) -O$(BUILD) proof.asm )
	CCP=$$(sed -n 's/^defc CCP_ORG = //p' $(BUILD)/bank.inc); \
	python3 $(HERE)../mk/section_image.py --build $(BUILD) --stem proof --length 65536 \
		--at code_reset=0 --before code_reset=0x100 \
		--at code_user=0x100 --tail code_user=0x101 \
		--at data_user=0x200 --before data_user=0x300 \
		--at code_task=0x300 --before code_task=$$CCP \
		--at code_bdos=$$CCP --tail code_bdos=0xF000 \
		--at data_asci0_rx=0xF000 --tail data_asci0_rx=0xF100 \
		--at data_asci0_tx=0xF100 --tail data_asci0_tx=0xF180 \
		--at data_asci1_rx=0xF200 --tail data_asci1_rx=0xF300 \
		--at data_asci1_tx=0xF300 --tail data_asci1_tx=0xF380 \
		--at code_common=0xF380 --before code_common=0xFF5D \
		--at data_canary=0xFF5D --tail data_canary=0xFF5E \
		--at code_vectors=0xFFE0 --tail code_vectors=0x10000

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
