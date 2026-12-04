# Monitor shell proof case. Builds from src/monitor.

HERE := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
REPO := $(abspath $(HERE)/../../..)
BUILD_ROOT ?= $(REPO)/build
MONITOR := $(BUILD_ROOT)/images/monitor/monitor.bin

.PHONY: all check clean

all: $(MONITOR)

$(MONITOR):
	$(MAKE) -C $(REPO)/src/monitor

check: $(MONITOR)
	$(HERE)check.sh

clean:
	rm -rf $(BUILD_ROOT)/images/monitor
