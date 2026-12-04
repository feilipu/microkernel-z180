# Boot loader proof case. Builds from src/boot.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
LOADER := $(BUILD_ROOT)/images/boot-loader/loader.bin

.PHONY: all check clean

all: $(LOADER)

$(LOADER):
	$(MAKE) -C $(REPO)/src/boot loader

check: $(LOADER)
	$(HERE)check.sh

clean:
	rm -rf $(BUILD_ROOT)/images/boot-loader
