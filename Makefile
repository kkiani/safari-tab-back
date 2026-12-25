APP      := build/Ctrl+Tab Back.app
STAMP    := build/.stamp
INSTALL  ?= $(HOME)/Applications
VERSION  := $(shell cat VERSION)
SOURCES  := $(wildcard App/* Extension/* Extension/Resources/*) scripts/build.sh VERSION
LSREG    := /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

.PHONY: all build test test-app debug universal install run dev zip watch clean

all: build

build: $(STAMP)

$(STAMP): $(SOURCES)
	@scripts/build.sh
	@touch $@

## Extension logic against a fake (and deliberately misbehaving) Safari. Needs Node 20+.
test:
	@node --test tests/

## Search ranking, address detection and bookmark parsing.
test-app:
	@mkdir -p build
	@swiftc -swift-version 5 -o build/palette-tests App/Page.swift App/PaletteSearch.swift App/Bookmarks.swift tests/palette/main.swift
	@build/palette-tests

debug:
	@CONFIG=debug scripts/build.sh

universal:
	@UNIVERSAL=1 scripts/build.sh

## Copy to ~/Applications, register with LaunchServices/pluginkit and (re)launch.
install: build
	@mkdir -p "$(INSTALL)"
	@pkill -x CtrlTabBack 2>/dev/null || true
	@rm -rf "$(INSTALL)/Ctrl+Tab Back.app"
	@ditto "$(APP)" "$(INSTALL)/Ctrl+Tab Back.app"
	@$(LSREG) -f -R "$(INSTALL)/Ctrl+Tab Back.app" >/dev/null 2>&1 || true
	@pluginkit -a "$(INSTALL)/Ctrl+Tab Back.app/Contents/PlugIns/CtrlTabBackExtension.appex" || true
	@echo "✓ installed to $(INSTALL)"

run: install
	@open "$(INSTALL)/Ctrl+Tab Back.app"

dev: run

zip: universal
	@cd build && ditto -c -k --keepParent "Ctrl+Tab Back.app" "CtrlTabBack-$(VERSION).zip"
	@echo "✓ build/CtrlTabBack-$(VERSION).zip"

## Rebuild + reinstall automatically whenever a source file changes (needs fswatch).
watch:
	@command -v fswatch >/dev/null || { echo "brew install fswatch"; exit 1; }
	@$(MAKE) run
	@fswatch -o -l 0.3 App Extension scripts | while read _; do $(MAKE) run || true; done

clean:
	@rm -rf build
