# Top-level build and proof interface for microkernel-z180.
#
# Targets:
#   make / make check     run the ten host proofs in manifest order
#   make check-<case>     run one proof case
#   make image-<case>     build one image without running its proof
#   make rom              pack rom/sc131.bin from src/ images
#   make rom-check        rebuild ROM twice and verify against rom/sc131.bin
#   make monitor-check    build and prove the monitor shell
#   make verify           check + rom-check + monitor-check
#   make list             print the ordered case manifest
#   make clean            remove build/ and rom/build/

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
BUILD_ROOT ?= $(HERE)build
PROOF_ROOT ?= $(BUILD_ROOT)/proofs
export BUILD_ROOT PROOF_ROOT

include $(HERE)tests/cases.mk

.PHONY: all check $(addprefix check-,$(CASES)) $(addprefix image-,$(CASES)) \
	rom rom-check monitor-check verify clean list

all: check

check: check-consoles-bank-switch

check-boot-smoke:
	$(MAKE) -C $(HERE)$(CASE_DIR_boot-smoke) check

check-boot-loader: check-boot-smoke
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

$(addprefix image-,$(CASES)): image-%:
	$(MAKE) -C $(HERE)$(CASE_DIR_$*) all

rom:
	$(MAKE) -C $(HERE)rom

rom-check: rom
	$(MAKE) -C $(HERE)rom check

monitor-check:
	$(MAKE) -C $(HERE)tests/shell/monitor check

verify: check rom-check monitor-check
	@echo "VERIFY PASS"

clean:
	rm -rf $(BUILD_ROOT) $(HERE)rom/build

list:
	@printf '%s\n' $(CASES)
