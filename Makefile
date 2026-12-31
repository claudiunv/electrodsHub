BLOOD ?= blood
BUILD_DIR ?= build

.PHONY: all build test lint integration demo clean

all: build

build:
	mkdir -p $(BUILD_DIR)
	$(BLOOD) build apps/server -o $(BUILD_DIR)/biomon-server
	$(BLOOD) build apps/tgam -o $(BUILD_DIR)/biomon-tgam
	$(BLOOD) build apps/mock-module -o $(BUILD_DIR)/biomon-mock-module
	$(BLOOD) build apps/probe -o $(BUILD_DIR)/biomon-probe

test:
	$(BLOOD) check
	$(BLOOD) test
	$(BLOOD) lint

integration:
	python3 tests/integration_test.py

demo: build
	$(BUILD_DIR)/biomon-server --verbose

clean:
	rm -rf $(BUILD_DIR)
