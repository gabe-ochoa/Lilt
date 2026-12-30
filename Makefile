export MACOSX_DEPLOYMENT_TARGET = 14.0
BUILD = .build
APP = dist/Lilt.app
FLAGS = -target $(shell uname -m)-apple-macos14.0 -swift-version 5 -O -module-cache-path $(BUILD)/cache -import-objc-header Sources/Probe.h -framework IOKit
CORE = Sources/Model.swift Sources/Traffic.swift Sources/Probe.swift

.PHONY: all test unit live verify
all: $(APP)/Contents/MacOS/Lilt

$(BUILD)/live: Tests/Live.swift $(CORE) Sources/Probe.h
	mkdir -p $(BUILD)
	swiftc $(FLAGS) $(filter %.swift,$^) -o $@

test: unit live

unit: $(CORE) Tests/Tests.swift
	mkdir -p $(BUILD)
	swiftc $(FLAGS) Tests/Tests.swift $(CORE) -o $(BUILD)/tests
	$(BUILD)/tests

live: $(BUILD)/live
	$(BUILD)/live

$(APP)/Contents/MacOS/Lilt: Sources/App.swift Sources/Panel.swift $(CORE) Sources/Probe.h Info.plist $(BUILD)/Lilt.icns LICENSE NOTICE Makefile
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
$(BUILD)/idle: Tests/Idle.swift Sources/Probe.swift Sources/Probe.h
	mkdir -p $(BUILD)
	swiftc $(FLAGS) $(filter %.swift,$^) -o $@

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
	swiftc -target x86_64-apple-macos14.0 -swift-version 5 -O -module-cache-path $(BUILD)/cache -import-objc-header Sources/Probe.h -framework IOKit Sources/*.swift -o $(BUILD)/Lilt-intel
	lipo $(BUILD)/Lilt-intel -verify_arch x86_64

# Swift code that the Blood packages link as static libraries. Run this before
# any `blood build` or `blood test`.
NATIVE = swiftc $(FLAGS) -wmo -parse-as-library -emit-library -static
.PHONY: blood-native
blood-native: blood/core/lib/libLiltProbe.a blood/app/lib/libLiltShell.a

blood/core/lib/libLiltProbe.a: Sources/Probe.swift blood/core/native/Platform.swift Sources/Probe.h Makefile
	mkdir -p $(@D)
	$(NATIVE) -module-name LiltProbe $(filter %.swift,$^) -o $@

blood/app/lib/libLiltShell.a: blood/app/native/StatusBar.swift Makefile
	mkdir -p $(@D)
	$(NATIVE) -module-name LiltShell $(filter %.swift,$^) -o $@
