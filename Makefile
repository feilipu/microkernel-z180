# Assemble increments 1-9 and run each host proof, in order.
# check-incN depends on check-inc(N-1), so the first failing proof
# stops the line and later increments are not started.
#
# Each incN/host/check.sh assembles that increment itself. `make check`
# is the whole build plus every proof.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))

.PHONY: all check clean \
	check-inc1 check-inc2 check-inc3 check-inc4 check-inc5 \
	check-inc6 check-inc7 check-inc8 check-inc9

all: check

check: check-inc9

check-inc1:
	$(MAKE) -C $(HERE)inc1 check

check-inc2: check-inc1
	$(MAKE) -C $(HERE)inc2 check

check-inc3: check-inc2
	$(MAKE) -C $(HERE)inc3 check

check-inc4: check-inc3
	$(MAKE) -C $(HERE)inc4 check

check-inc5: check-inc4
	$(MAKE) -C $(HERE)inc5 check

check-inc6: check-inc5
	$(MAKE) -C $(HERE)inc6 check

check-inc7: check-inc6
	$(MAKE) -C $(HERE)inc7 check

check-inc8: check-inc7
	$(MAKE) -C $(HERE)inc8 check

check-inc9: check-inc8
	$(MAKE) -C $(HERE)inc9 check

clean:
	$(MAKE) -C $(HERE)inc1 clean
	$(MAKE) -C $(HERE)inc2 clean
	$(MAKE) -C $(HERE)inc3 clean
	$(MAKE) -C $(HERE)inc4 clean
	$(MAKE) -C $(HERE)inc5 clean
	$(MAKE) -C $(HERE)inc6 clean
	$(MAKE) -C $(HERE)inc7 clean
	$(MAKE) -C $(HERE)inc8 clean
	$(MAKE) -C $(HERE)inc9 clean
