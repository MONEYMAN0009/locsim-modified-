GO ?= go
IPHONEOS_DEPLOYMENT_TARGET ?= 17.4
OUT_DIR ?= $(CURDIR)/out
BUILD_DIR ?= $(CURDIR)/.build
GOROOT_COPY := $(BUILD_DIR)/goroot
REAL_GOROOT := $(shell $(GO) env GOROOT 2>/dev/null)

.PHONY: test vet build-host build-ios clean

test:
	$(GO) test -race ./...

vet:
	$(GO) vet ./...

build-host:
	mkdir -p "$(OUT_DIR)"
	CGO_ENABLED=1 $(GO) build -trimpath -buildmode=c-archive -o "$(OUT_DIR)/liblocsim-wg-bridge-host.a" ./cmd/bridge

$(GOROOT_COPY)/.prepared: patches/goruntime-boottime-over-monotonic.diff
	@test -n "$(REAL_GOROOT)" || (echo "Go toolchain not found"; exit 1)
	mkdir -p "$(GOROOT_COPY)"
	rsync -a --delete --exclude=pkg/obj/go-build "$(REAL_GOROOT)/" "$(GOROOT_COPY)/"
	patch -p1 -f -N -r- -d "$(GOROOT_COPY)" < "$<"
	touch "$@"

build-ios: $(GOROOT_COPY)/.prepared
	@SDKROOT="$$(xcrun --sdk iphoneos --show-sdk-path)" ; \
	IOS_CC="$$(xcrun --sdk iphoneos --find clang)" ; \
	test -n "$$SDKROOT" && test -n "$$IOS_CC" || (echo "Xcode iOS SDK and clang are required for build-ios"; exit 1) ; \
	CFLAGS_PREFIX="-isysroot $$SDKROOT -arch arm64 -miphoneos-version-min=$(IPHONEOS_DEPLOYMENT_TARGET)" ; \
	GOROOT="$(GOROOT_COPY)" GOOS=ios GOARCH=arm64 CGO_ENABLED=1 \
		CC="$$IOS_CC" CGO_CFLAGS="$$CFLAGS_PREFIX" CGO_LDFLAGS="$$CFLAGS_PREFIX" \
		"$(REAL_GOROOT)/bin/go" build -trimpath -ldflags=-w \
		-buildmode=c-archive -o "$(OUT_DIR)/liblocsim-wg-bridge-ios.a" ./cmd/bridge

clean:
	rm -rf "$(BUILD_DIR)" "$(OUT_DIR)/liblocsim-wg-bridge-host.a" \
		"$(OUT_DIR)/liblocsim-wg-bridge-host.h" \
		"$(OUT_DIR)/liblocsim-wg-bridge-ios.a" \
		"$(OUT_DIR)/liblocsim-wg-bridge-ios.h"
