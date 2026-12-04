# 512 KB SC131 ROM. Rebuilds the shipped boot and system images under
# BUILD_ROOT/images/, then rom/pack.py writes rom/sc131.bin.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/..)
BUILD_ROOT ?= $(REPO)/build
SMOKE   := $(BUILD_ROOT)/images/boot-smoke/smoke.bin
LOADER  := $(BUILD_ROOT)/images/boot-loader/loader.bin
LMAP    := $(BUILD_ROOT)/images/boot-loader/loader.map
SYSTEM  := $(BUILD_ROOT)/images/system/system.bin

.PHONY: all check clean images

all: $(HERE)sc131.bin

# Phony so a newer source cannot leave sc131.bin stale.
images:
	$(MAKE) -C $(REPO)/src/boot all
	$(MAKE) -C $(REPO)/src/kernel all

$(HERE)sc131.bin: $(HERE)pack.py images
	python3 $(HERE)pack.py \
		--smoke $(SMOKE) \
		--loader $(LOADER) \
		--loader-map $(LMAP) \
		--system $(SYSTEM) \
		--output $@

check: all
	BUILD_ROOT=$(BUILD_ROOT) $(REPO)/tests/rom/check.sh

clean:
	rm -rf $(HERE)build $(BUILD_ROOT)/rom
