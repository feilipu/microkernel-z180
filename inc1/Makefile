# Increment 1 smoke image. z88dk-z80asm only: the +scz180 CRT is not linked.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD := $(HERE)build

.PHONY: all clean check

all: $(BUILD)/smoke.bin

$(BUILD)/smoke.bin: $(HERE)smoke.asm $(HERE)z180.inc
	mkdir -p $(BUILD)
	( cd $(HERE) && $(Z80ASM) -mz180 -b -m -s -I. -Obuild smoke.asm )

check: all
	$(HERE)host/check.sh

clean:
	rm -rf $(BUILD)
