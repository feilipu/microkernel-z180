# src/kernel/Makefile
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
# Shipped system image: kernel nucleus, CP/M bank client, and disk server.
# z88dk-z80asm links the published classic minifat. The +scz180 CRT is not
# linked. ASCI is adapted. See docs/upstream/z88dk-additions.md.

Z80ASM := z88dk-z80asm
HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../..)
BUILD_ROOT ?= $(REPO)/build
BUILD := $(BUILD_ROOT)/images/system
PRODUCT_DIR := $(BUILD_ROOT)/images/product
MON := $(BUILD_ROOT)/images/monitor/monitor.bin
BOOT_DIR := $(BUILD_ROOT)/images/boot-rom
PLAN_DIR := $(BUILD_ROOT)/images/plan
BOOT_BIN := $(BOOT_DIR)/bootrom_code_boot.bin
PLAN_PAYLOAD := $(PLAN_DIR)/planload_code_payload.bin
CPM := $(REPO)/src/cpm
DISK := $(REPO)/src/disk
BOOT := $(REPO)/src/boot
CPM_IDE ?= $(error Set CPM_IDE to a checkout of https://github.com/feilipu/CPM-IDE)
Z88DK ?= $(error Set Z88DK to a checkout of https://github.com/z88dk/z88dk)

.PHONY: all clean check product plan

all: $(BUILD)/system.bin

$(BUILD)/system.bin: $(HERE)system.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(DISK)/disk.asm $(DISK)/ramdisk.asm \
		$(CPM)/bdos.asm $(CPM)/tasks.asm $(CPM)/spawn.asm \
		$(CPM)/size.asm $(CPM)/page0.asm \
		$(REPO)/tools/adapt/drives_consoles.py $(REPO)/tools/rx_order.py \
		$(REPO)/tools/tx_nest.py \
		$(REPO)/tests/fixtures/mkfat_system.py \
		$(REPO)/tools/bank_org.py $(REPO)/tools/z88dk_link.py $(REPO)/tools/section_image.py \
		$(REPO)/tools/require_build.py
	mkdir -p $(BUILD)
	python3 $(REPO)/tools/require_build.py --cpm-ide $(CPM_IDE) \
		--z88dk $(Z88DK) --bdos --shadow $(HERE)cpm22ccp.asm
	Z88DK=$(Z88DK) CPM_IDE=$(CPM_IDE) python3 $(REPO)/tools/adapt/drives_consoles.py $(BUILD)
	python3 $(REPO)/tools/rx_order.py $(BUILD)
	python3 $(REPO)/tools/tx_nest.py $(BUILD)
	( cd $(CPM) && $(Z80ASM) -mz180 -b -m -s -I. -I$(HERE) -I$(BUILD) -O$(BUILD) size.asm )
	python3 $(REPO)/tools/bank_org.py --profile system --page 0xE900 $(BUILD)/size.map $(BUILD)/bank.inc
	printf 'defc HOST_BUILD = 1\ndefc PRODUCT = 0\n' > $(BUILD)/host.inc
	python3 $(REPO)/tools/z88dk_link.py --set drives --root $(Z88DK) --here $(HERE) --build $(BUILD) \
		--stem system -I$(CPM) -I$(DISK) \
		--ceiling-file $(BUILD)/bank.inc --ceiling-minus 0x800 \
		--common-head 0xF000 --ring-base 0xC000

check: all
	$(REPO)/tests/storage/system/check.sh

$(MON):
	python3 $(REPO)/tools/require_build.py --cpm-ide $(CPM_IDE) \
		--z88dk $(Z88DK) --bdos --shadow $(HERE)cpm22ccp.asm
	$(MAKE) -C $(REPO)/src/monitor CPM_IDE=$(CPM_IDE)

product: $(PRODUCT_DIR)/kern.bin

plan: $(PLAN_DIR)/socket.bin $(REPO)/product.ihx $(PLAN_DIR)/above-sector0.bin

$(BOOT_BIN): $(BOOT)/bootrom.asm $(BOOT)/payload.asm $(BOOT)/kernelstub.asm \
		$(BOOT)/shellstub.asm $(BOOT)/z180.inc
	mkdir -p $(BOOT_DIR)
	rm -f $(BOOT_DIR)/bootrom.bin $(BOOT_DIR)/bootrom_*.bin $(BOOT_DIR)/bootrom.map
	( cd $(BOOT) && $(Z80ASM) -mz180 -b -m -s -I. -O$(BOOT_DIR) \
		bootrom.asm payload.asm kernelstub.asm shellstub.asm )

$(PLAN_PAYLOAD): $(BOOT)/planload.asm $(BOOT)/z180.inc
	mkdir -p $(PLAN_DIR)
	rm -f $(PLAN_DIR)/planload.bin $(PLAN_DIR)/planload_*.bin $(PLAN_DIR)/planload.map
	( cd $(BOOT) && $(Z80ASM) -mz180 -b -m -s -I. -O$(PLAN_DIR) planload.asm )

$(PRODUCT_DIR)/system-raw.bin: $(HERE)system.asm $(HERE)nucleus.asm $(HERE)z180.inc \
		$(DISK)/disk.asm $(DISK)/ramdisk.asm \
		$(CPM)/bdos.asm $(CPM)/tasks.asm $(CPM)/spawn.asm \
		$(CPM)/size.asm $(CPM)/page0.asm \
		$(REPO)/tools/adapt/drives_consoles.py $(REPO)/tools/rx_order.py \
		$(REPO)/tools/tx_nest.py $(REPO)/tools/rx_rie.py \
		$(REPO)/tools/tx_drain.py \
		$(REPO)/tests/fixtures/mkfat_system.py \
		$(REPO)/tools/bank_org.py $(REPO)/tools/z88dk_link.py $(REPO)/tools/section_image.py \
		$(REPO)/tools/require_build.py \
		$(REPO)/tools/cpm_path.py $(REPO)/src/monitor/flash.asm \
		$(REPO)/src/monitor/monitor.asm $(MON)
	mkdir -p $(PRODUCT_DIR)
	python3 $(REPO)/tools/require_build.py --cpm-ide $(CPM_IDE) \
		--z88dk $(Z88DK) --bdos \
		--shadow $(HERE)cpm22ccp.asm --shadow $(REPO)/src/monitor/cpm22ccp.asm
	Z88DK=$(Z88DK) CPM_IDE=$(CPM_IDE) python3 $(REPO)/tools/adapt/drives_consoles.py $(PRODUCT_DIR)
	python3 $(REPO)/tools/rx_order.py $(PRODUCT_DIR)
	python3 $(REPO)/tools/tx_nest.py $(PRODUCT_DIR)
	python3 $(REPO)/tools/rx_rie.py $(PRODUCT_DIR)
	python3 $(REPO)/tools/tx_drain.py $(PRODUCT_DIR)
	( cd $(CPM) && $(Z80ASM) -mz180 -b -m -s -I. -I$(HERE) -I$(PRODUCT_DIR) -O$(PRODUCT_DIR) size.asm )
	python3 $(REPO)/tools/bank_org.py --profile system --page 0xE900 $(PRODUCT_DIR)/size.map $(PRODUCT_DIR)/bank.inc
	printf 'defc HOST_BUILD = 0\ndefc PRODUCT = 1\n' > $(PRODUCT_DIR)/host.inc
	python3 $(REPO)/tools/cpm_path.py emit $(MON:.bin=.map) $(PRODUCT_DIR)/cpm_path.inc
	python3 $(REPO)/tools/z88dk_link.py --set drives --root $(Z88DK) --here $(HERE) --build $(PRODUCT_DIR) \
		--stem system -I$(CPM) -I$(DISK) -I$(REPO)/src -I$(REPO)/src/monitor \
		-I$(CPM_IDE)/common \
		--ceiling-file $(PRODUCT_DIR)/bank.inc --ceiling-minus 0x800 \
		--common-head 0xF000 --ring-base 0xFB80 --bank-origin 0x1000
	cp $(PRODUCT_DIR)/system.bin $(PRODUCT_DIR)/system-raw.bin
	python3 $(REPO)/tools/cpm_path.py check $(MON:.bin=.map) $(PRODUCT_DIR)/system.map

# kern.bin is the linked 64 KB image. It is not a socket and it is not
# burned. `plan` writes build/images/plan/socket.bin and product.ihx.
$(PRODUCT_DIR)/kern.bin: $(PRODUCT_DIR)/system-raw.bin
	cp $(PRODUCT_DIR)/system-raw.bin $(PRODUCT_DIR)/kern.bin

$(PLAN_DIR)/socket.bin: $(PRODUCT_DIR)/system-raw.bin $(BOOT_BIN) $(PLAN_PAYLOAD) \
		$(REPO)/tools/pack_plan.py
	python3 $(REPO)/tools/pack_plan.py \
		--boot $(BOOT_BIN) \
		--payload $(PLAN_PAYLOAD) \
		--payload-map $(PLAN_DIR)/planload.map \
		--product $(PRODUCT_DIR)/system-raw.bin \
		--product-map $(PRODUCT_DIR)/system.map \
		--cpm $(PRODUCT_DIR)/system-raw.bin \
		--out $(PLAN_DIR)/socket.bin \
		--ihx $(REPO)/product.ihx \
		--partial $(PLAN_DIR)/above-sector0.bin

# socket.bin is the source. These two files are that image in other forms.
# A current socket.bin still refreshes them when either file is missing.
$(REPO)/product.ihx $(PLAN_DIR)/above-sector0.bin: $(PLAN_DIR)/socket.bin \
		$(REPO)/tools/pack_plan.py
	python3 $(REPO)/tools/pack_plan.py \
		--from-bin $(PLAN_DIR)/socket.bin \
		--ihx $(REPO)/product.ihx \
		--partial $(PLAN_DIR)/above-sector0.bin

clean:
	rm -rf $(BUILD) $(PRODUCT_DIR) $(BOOT_DIR) $(PLAN_DIR)
