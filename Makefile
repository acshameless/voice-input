APP_NAME := VoiceInput
BUNDLE_ID := com.voiceinput.app
BUILD_DIR := build
APP_BUNDLE := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS_DIR := $(APP_BUNDLE)/Contents
MACOS_DIR := $(CONTENTS_DIR)/MacOS
RESOURCES_DIR := $(CONTENTS_DIR)/Resources
INSTALL_DIR := /Applications
CODESIGN_IDENTITY ?= -

SWIFT_BUILD_DIR := .build/release
EXECUTABLE := $(SWIFT_BUILD_DIR)/$(APP_NAME)

.PHONY: all build run install clean test

all: build

build:
	swift build -c release
	@rm -rf "$(APP_BUNDLE)"
	@mkdir -p "$(MACOS_DIR)" "$(RESOURCES_DIR)"
	@cp "$(EXECUTABLE)" "$(MACOS_DIR)/$(APP_NAME)"
	@cp Resources/Info.plist "$(CONTENTS_DIR)/Info.plist"
	@cp Resources/AppIcon.icns "$(RESOURCES_DIR)/AppIcon.icns"
	@cp LICENSE "$(RESOURCES_DIR)/LICENSE"
	@chmod +x "$(MACOS_DIR)/$(APP_NAME)"
	codesign --force --deep --sign "$(CODESIGN_IDENTITY)" \
		--identifier "$(BUNDLE_ID)" \
		--entitlements Resources/VoiceInput.entitlements \
		"$(APP_BUNDLE)"
	@echo "Built and signed $(APP_BUNDLE)"

run: build
	@pkill -x "$(APP_NAME)" 2>/dev/null || true
	open "$(APP_BUNDLE)"

install: build
	@pkill -x "$(APP_NAME)" 2>/dev/null || true
	rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	cp -R "$(APP_BUNDLE)" "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "Installed to $(INSTALL_DIR)/$(APP_NAME).app"

test:
	swift test

clean:
	swift package clean
	rm -rf "$(BUILD_DIR)" .build
