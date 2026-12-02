# 512 KB SC131 ROM. The recipe rebuilds the landed images, then
# rom/pack.py writes rom/sc131.bin. ROM_PROOF is the drives-consoles
# build directory. It is not PROOF_ROOT: the top-level makefile exports
# that name for the host proofs.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/..)
ROM_PROOF ?= $(HERE)build/proof

.PHONY: all check clean images

all: $(HERE)sc131.bin

# Phony so a newer component source cannot leave sc131.bin stale.
# The component makefiles still skip work that is already built.
images:
	$(MAKE) -C $(REPO)/startup
	$(MAKE) -C $(REPO)/bank-loader
	$(MAKE) -C $(REPO)/drives-consoles PROOF_ROOT=$(ROM_PROOF)

$(HERE)sc131.bin: $(HERE)pack.py images
	python3 $(HERE)pack.py \
		--smoke $(REPO)/startup/build/smoke.bin \
		--loader $(REPO)/bank-loader/build/loader.bin \
		--loader-map $(REPO)/bank-loader/build/loader.map \
		--system $(ROM_PROOF)/drives-consoles/build/proof.bin \
		--output $@

check: all
	ROM_PROOF=$(ROM_PROOF) $(HERE)host/check.sh

clean:
	rm -rf $(HERE)build
