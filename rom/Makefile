# rom/Makefile
#
# Copyright (c) November 2026 Phillip Stevens (feilipu)
#
# Permission is hereby granted, free of charge, to any person obtaining a copy
# of this software and associated documentation files (the "Software"), to deal
# in the Software without restriction, including without limitation the rights
# to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
# copies of the Software, and to permit persons to whom the Software is
# furnished to do so, subject to the following conditions:
#
# The above copyright notice and this permission notice shall be included in all
# copies or substantial portions of the Software.
#
# THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
# IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
# FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
# AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
# LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
# OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
# SOFTWARE.
#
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
