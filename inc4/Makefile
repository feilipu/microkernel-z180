# Increment 4 kernel-mode entry. z88dk-z80asm only: no CRT, no earlier image.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := $(HERE)build

.PHONY: all clean check

all: $(BUILD)/proof.bin

$(BUILD)/proof.bin: $(HERE)proof.asm $(HERE)entry.asm $(HERE)z180.inc
	mkdir -p $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -Obuild proof.asm )

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
