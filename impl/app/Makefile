# Apple Xcode tools, matching MntKit's standalone Swift packaging flow. No Theos.
SHELL := /bin/bash
.DEFAULT_GOAL := all
ifeq ($(origin CC),default)
CC := $(shell xcrun --sdk iphoneos -f clang 2>/dev/null)
endif
SWIFTC ?= $(shell xcrun --sdk iphoneos -f swiftc 2>/dev/null)
SDK ?= $(shell xcrun --sdk iphoneos --show-sdk-path 2>/dev/null)
ARCHS ?= arm64e
LDID ?= ldid
LIPO ?= lipo
ROOTHIDE_INC ?=
ROOTHIDE_LIB ?=
APP := build/HeaderDump.app
SOURCES := $(wildcard Sources/*.swift)
BRIDGES := $(wildcard Bridge/*.m)
RESOURCES := $(shell find Resources -type f)
RH_C := $(if $(ROOTHIDE_INC),-I"$(ROOTHIDE_INC)")
RH_L := $(if $(ROOTHIDE_LIB),-L"$(ROOTHIDE_LIB)") -lroothide

.PHONY: all clean icons check-tools
all: $(APP)/.signed

check-tools:
	@test -n "$(SDK)" -a -d "$(SDK)" || { echo 'Set SDK to an iPhoneOS SDK'; exit 1; }
	@test -n "$(SWIFTC)" -a -n "$(CC)" || { echo 'Set SWIFTC and CC to Apple Xcode tools'; exit 1; }
	@test -n "$(strip $(ARCHS))" || { echo 'ARCHS must not be empty'; exit 1; }

$(APP)/.signed: $(SOURCES) $(BRIDGES) Bridge/HDBridge.h $(RESOURCES) HeaderDump.entitlements Makefile | check-tools
	@mkdir -p "$(APP)"
	@set -euo pipefail; slices=(); \
	for arch in $(ARCHS); do \
	  pac=(); if [[ "$$arch" = arm64e ]]; then pac=(-fno-ptrauth-objc-class-ro); fi; \
	  "$(CC)" -target "$$arch-apple-ios15.0" -isysroot "$(SDK)" -O2 -fobjc-arc -fblocks $${pac[@]+"$${pac[@]}"} $(RH_C) -c Bridge/HDBridge.m -o "build/bridge.$$arch.o"; \
	  swiftpac=(); if [[ "$$arch" = arm64e ]]; then swiftpac=(-Xcc -fno-ptrauth-objc-class-ro); fi; \
	  SDKROOT="$(SDK)" "$(SWIFTC)" -target "$$arch-apple-ios15.0" -sdk "$(SDK)" -swift-version 5 -O -wmo -module-name HeaderDump \
	    -import-objc-header Bridge/HDBridge.h $${swiftpac[@]+"$${swiftpac[@]}"} \
	    -Xclang-linker -isysroot -Xclang-linker "$(SDK)" $(SOURCES) "build/bridge.$$arch.o" \
	    -framework UIKit -framework Foundation $(RH_L) -o "build/HeaderDump.$$arch"; \
	  slices+=("build/HeaderDump.$$arch"); \
	done; \
	if (( $${#slices[@]} == 1 )); then cp "$${slices[0]}" "$(APP)/HeaderDump"; \
	else "$(LIPO)" -create "$${slices[@]}" -output "$(APP)/HeaderDump"; fi
	cp -R Resources/. "$(APP)/"
	chmod 0755 "$(APP)/HeaderDump"
	"$(LDID)" -SHeaderDump.entitlements "$(APP)/HeaderDump"
	touch "$@"

# Generated PNGs are checked in; Pillow is needed only to regenerate them.
icons:
	python3 icon/make_icon.py

clean:
	rm -rf build
