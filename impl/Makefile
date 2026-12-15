# HeaderDump RootHide build. Requires Apple's Xcode iPhoneOS SDK and clang.
SHELL := /bin/bash
.DEFAULT_GOAL := all

ifeq ($(origin CC),default)
CC := $(shell xcrun --sdk iphoneos -f clang 2>/dev/null)
endif
SDK ?= $(shell xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
LIPO ?= $(shell xcrun -f lipo 2>/dev/null)
LDID ?= ldid
SWIFTC ?= $(shell xcrun --sdk iphoneos -f swiftc 2>/dev/null)
ARCHS ?= arm64e
SCHEME := roothide

.PHONY: all package app ipsw clean
all: package

package:
	CC='$(CC)' SDK='$(SDK)' LIPO='$(LIPO)' LDID='$(LDID)' SWIFTC='$(SWIFTC)' ARCHS='$(ARCHS)' SCHEME=roothide scripts/package-local.sh

# Hook for the app work in Part 2. package-local.sh picks up this product when it exists.
app:
	@if [[ -f app/Makefile ]]; then $(MAKE) -C app; else echo 'HeaderDump.app source is not present yet'; fi

ipsw:
	CC='$(CC)' SDK='$(SDK)' LDID='$(LDID)' third_party/ipsw/build.sh

clean:
	rm -rf build packages
