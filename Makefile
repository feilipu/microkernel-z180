# Makefile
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
# Top-level build interface.
# The default target is the preemptive kernel. The shell is a task in it.
#
# Targets:
#   make / make check     DMA0 probe, nucleus proofs, then the product gate
#   make -C src/monitor   write build/images/monitor/monitor.bin
#   make monitor-check    build the shell and run its host check
#   make flash-check      build the shell and run the standalone flash proof
#   make check-<case>     run one nucleus proof case
#   make image-<case>     build one nucleus image without its proof
#   make plan             pack socket.bin, product.ihx, and the 508 KB partial
#   make verify           nucleus suite and shell check
#   make list             print the ordered nucleus case manifest
#   make clean            remove build/

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD_ROOT ?= $(HERE)build
PROOF_ROOT ?= $(BUILD_ROOT)/proofs
export BUILD_ROOT PROOF_ROOT

include $(HERE)tests/cases.mk

.PHONY: all check $(addprefix check-,$(CASES)) $(addprefix image-,$(CASES)) \
	check-dma-probe monitor-check flash-check plan verify clean list

all: check

check: check-boot-rom

check-dma-probe:
	$(MAKE) -C $(HERE)tests/host/dma-probe check

check-boot-loader: check-dma-probe
	$(MAKE) -C $(HERE)$(CASE_DIR_boot-loader) check

check-kernel-switch: check-boot-loader
	$(MAKE) -C $(HERE)$(CASE_DIR_kernel-switch) check

check-kernel-interrupt: check-kernel-switch
	$(MAKE) -C $(HERE)$(CASE_DIR_kernel-interrupt) check

check-kernel-tick: check-kernel-interrupt
	$(MAKE) -C $(HERE)$(CASE_DIR_kernel-tick) check

check-io-console: check-kernel-tick
	$(MAKE) -C $(HERE)$(CASE_DIR_io-console) check

check-io-personality: check-io-console
	$(MAKE) -C $(HERE)$(CASE_DIR_io-personality) check

check-storage-disk: check-io-personality
	$(MAKE) -C $(HERE)$(CASE_DIR_storage-disk) check

check-storage-system: check-storage-disk
	$(MAKE) -C $(HERE)$(CASE_DIR_storage-system) check

check-consoles-bank-switch: check-storage-system
	$(MAKE) -C $(HERE)$(CASE_DIR_consoles-bank-switch) check

check-consoles-roam: check-consoles-bank-switch
	$(MAKE) -C $(HERE)$(CASE_DIR_consoles-roam) check

check-storage-product: check-consoles-roam
	$(MAKE) -C $(HERE)$(CASE_DIR_storage-product) check

check-storage-lifecycle: check-storage-product
	$(MAKE) -C $(HERE)$(CASE_DIR_storage-lifecycle) check

check-boot-rom: check-storage-lifecycle
	$(MAKE) -C $(HERE)$(CASE_DIR_boot-rom) check

$(addprefix image-,$(CASES)): image-%:
	$(MAKE) -C $(HERE)$(CASE_DIR_$*) all

plan:
	$(MAKE) -C $(HERE)src/kernel plan

monitor-check:
	$(MAKE) -C $(HERE)tests/shell/monitor check

flash-check:
	$(MAKE) -C $(HERE)tests/shell/flash check

verify: check monitor-check flash-check
	@echo "VERIFY PASS"

clean:
	rm -rf $(BUILD_ROOT)

list:
	@printf '%s\n' $(CASES)
