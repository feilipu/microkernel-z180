# Boot smoke proof case. Builds from src/boot.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
SMOKE := $(BUILD_ROOT)/images/boot-smoke/smoke.bin

.PHONY: all check clean

all: $(SMOKE)

$(SMOKE):
	$(MAKE) -C $(REPO)/src/boot smoke

check: $(SMOKE)
	$(HERE)check.sh

clean:
	rm -rf $(BUILD_ROOT)/images/boot-smoke
