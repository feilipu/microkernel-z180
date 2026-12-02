# Assemble the component images and run each host proof, in order.
# Each proof depends on the previous one, so the first failure stops
# the line. The order is the order the machine was brought up:
# startup, bank-loader, kernel-switch, interrupt-entry, tick-scheduler,
# console-io, cpm-personality, disk-filesystem, drives-consoles,
# then the bank-switch host image. The socket image stays drives-consoles.
#
# Each component's host/check.sh assembles that image itself.
# `make check` is the whole build plus every proof.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
PROOF_ROOT ?= /home/phillip/firstmate/data/mk-restructure
export PROOF_ROOT

.PHONY: all check clean rom \
	check-startup check-bank-loader check-kernel-switch \
	check-interrupt-entry check-tick-scheduler check-console-io \
	check-cpm-personality check-disk-filesystem check-drives-consoles \
	check-bank-switch

all: check

check: check-bank-switch

check-startup:
	$(MAKE) -C $(HERE)startup check

check-bank-loader: check-startup
	$(MAKE) -C $(HERE)bank-loader check

check-kernel-switch: check-bank-loader
	$(MAKE) -C $(HERE)kernel-switch check

check-interrupt-entry: check-kernel-switch
	$(MAKE) -C $(HERE)interrupt-entry check

check-tick-scheduler: check-interrupt-entry
	$(MAKE) -C $(HERE)tick-scheduler check

check-console-io: check-tick-scheduler
	$(MAKE) -C $(HERE)console-io check

check-cpm-personality: check-console-io
	$(MAKE) -C $(HERE)cpm-personality check

check-disk-filesystem: check-cpm-personality
	$(MAKE) -C $(HERE)disk-filesystem check

check-drives-consoles: check-disk-filesystem
	$(MAKE) -C $(HERE)drives-consoles check

check-bank-switch: check-drives-consoles
	$(MAKE) -C $(HERE)bank-switch check

# Socket image. rom/sc131.bin. This target does not run the host proofs.
rom:
	$(MAKE) -C $(HERE)rom

clean:
	$(MAKE) -C $(HERE)rom clean
	$(MAKE) -C $(HERE)startup clean
	$(MAKE) -C $(HERE)bank-loader clean
	$(MAKE) -C $(HERE)kernel-switch clean
	$(MAKE) -C $(HERE)interrupt-entry clean
	$(MAKE) -C $(HERE)tick-scheduler clean
	$(MAKE) -C $(HERE)console-io clean
	$(MAKE) -C $(HERE)cpm-personality clean
	$(MAKE) -C $(HERE)disk-filesystem clean
	$(MAKE) -C $(HERE)drives-consoles clean
	$(MAKE) -C $(HERE)bank-switch clean
