export MACOSX_DEPLOYMENT_TARGET = 14.0
BUILD = .build
APP = dist/Lilt.app
FLAGS = -target $(shell uname -m)-apple-macos14.0 -swift-version 5 -O -module-cache-path $(BUILD)/cache -import-objc-header Sources/Probe.h -framework IOKit
CORE = Sources/Model.swift Sources/Traffic.swift $(BUILD)/probe.o

.PHONY: all test unit live verify
all: $(APP)/Contents/MacOS/Lilt

$(BUILD)/probe.o: Sources/Probe.c Sources/Probe.h
	mkdir -p $(BUILD)
	clang -mmacosx-version-min=14.0 -Wall -Wextra -O2 -c $< -o $@

$(BUILD)/live: Tests/Live.swift $(CORE)
	swiftc $(FLAGS) $^ -o $@

test: unit live

unit: $(CORE) Tests/Tests.swift
	swiftc $(FLAGS) Tests/Tests.swift $(CORE) -o $(BUILD)/tests
	$(BUILD)/tests

live: $(BUILD)/live
	$(BUILD)/live

$(APP)/Contents/MacOS/Lilt: Sources/App.swift Sources/Panel.swift $(CORE) Info.plist $(BUILD)/Lilt.icns LICENSE NOTICE Makefile
	mkdir -p $(APP)/Contents/MacOS $(APP)/Contents/Resources
	cp Info.plist $(APP)/Contents/
	cp $(BUILD)/Lilt.icns LICENSE NOTICE $(APP)/Contents/Resources/
	swiftc $(FLAGS) Sources/App.swift Sources/Panel.swift $(CORE) -o $@
	codesign --force --sign - --options runtime $(APP)
	codesign --verify --strict $(APP)

$(BUILD)/Lilt.icns: Icon.swift
	mkdir -p .build/Lilt.iconset
	swift -module-cache-path .build/cache Icon.swift

preview: Tests/Preview.swift Sources/App.swift Sources/Panel.swift $(CORE)
	mkdir -p .build/LiltRender.app/Contents/MacOS
	sed 's/Lilt/LiltRender/g' Info.plist > .build/LiltRender.app/Contents/Info.plist
	swiftc $(FLAGS) -D PREVIEW $^ -o .build/LiltRender.app/Contents/MacOS/LiltRender
	codesign -fs - .build/LiltRender.app

.PHONY: idle package preview
$(BUILD)/idle: $(BUILD)/probe.o Tests/Idle.c
	clang Tests/Idle.c $< -framework IOKit -framework CoreFoundation -o $(BUILD)/idle

idle: $(BUILD)/idle
	$(BUILD)/idle

package: all
	codesign --verify --strict $(APP)
	ditto -c -k --norsrc --keepParent $(APP) dist/Lilt-macOS-$(shell uname -m).zip

verify: package
	plutil -lint $(APP)/Contents/Info.plist
	@set -eu; check=$$(mktemp -d); trap 'rm -rf "$$check"' EXIT; \
	ditto -x -k dist/Lilt-macOS-$(shell uname -m).zip "$$check"; \
	codesign --verify --strict "$$check/Lilt.app"; \
	cmp $(APP)/Contents/MacOS/Lilt "$$check/Lilt.app/Contents/MacOS/Lilt"; \
	cmp LICENSE "$$check/Lilt.app/Contents/Resources/LICENSE"; \
	cmp NOTICE "$$check/Lilt.app/Contents/Resources/NOTICE"

.PHONY: intel
intel:
	mkdir -p $(BUILD)
	clang -target x86_64-apple-macos14.0 -Wall -Wextra -O2 -c Sources/Probe.c -o $(BUILD)/intel.o
	swiftc -target x86_64-apple-macos14.0 -swift-version 5 -O -module-cache-path $(BUILD)/cache -import-objc-header Sources/Probe.h -framework IOKit Sources/*.swift $(BUILD)/intel.o -o $(BUILD)/Lilt-intel
	lipo -verify_arch x86_64 $(BUILD)/Lilt-intel
