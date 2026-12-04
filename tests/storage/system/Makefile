# Shipped system image proof case. Builds from src/kernel, src/cpm, src/disk.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
SYSTEM := $(BUILD_ROOT)/images/system/system.bin

.PHONY: all check clean

all: $(SYSTEM)

$(SYSTEM):
	$(MAKE) -C $(REPO)/src/kernel

check: $(SYSTEM)
	$(HERE)check.sh

clean:
	rm -rf $(BUILD_ROOT)/images/system
