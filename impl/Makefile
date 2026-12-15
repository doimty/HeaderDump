# Apple Xcode toolchain; RootHide only. See docs/IPSW.md for the helper build.
SHELL := /bin/bash
.DEFAULT_GOAL := all

ifeq ($(origin CC),default)
CC := $(shell xcrun --sdk iphoneos -f clang 2>/dev/null)
endif
CC ?= $(shell xcrun --sdk iphoneos -f clang 2>/dev/null)
SDK ?= $(shell xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
SWIFTC ?= $(shell xcrun --sdk iphoneos -f swiftc 2>/dev/null)
LIPO ?= $(shell xcrun -f lipo 2>/dev/null)
STRIP ?= $(shell xcrun -f strip 2>/dev/null)
LDID ?= ldid
ARCHS ?= arm64 arm64e
SCHEME := roothide
BUNDLE_IPSW ?= 1

export CC SDK SWIFTC LIPO STRIP LDID ARCHS SCHEME BUNDLE_IPSW
export ROOTHIDE_INC ROOTHIDE_LIB

.PHONY: all package app ipsw clean
all: package

# package-local.sh builds the native tools and invokes the app's own Makefile.
# Its stdout contains only the absolute deb path; compiler/make logs go to stderr.
package:
	@./scripts/package-local.sh

app:
	@$(MAKE) -C app

ipsw:
	@./third_party/ipsw/build-ipsw.sh

clean:
	rm -rf build third_party/ipsw/build ../out
