APP_NAME := Vane
BUNDLE := dist/$(APP_NAME).app
RELEASE_BIN := .build/release/$(APP_NAME)
CLI_BIN := .build/release/vane-cli

.PHONY: all test build icon release package bundle install clean bench

VERSION ?= $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
BUILD_NUM ?= $(shell /usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info.plist)

all: test release

test:
	swift run VaneTests

build:
	swift build

icon:
	./scripts/build-icns.sh assets/icon.png Resources/AppIcon.icns

release:
	swift build -c release -Xswiftc -Osize -Xlinker -dead_strip
	rm -rf $(BUNDLE)
	mkdir -p $(BUNDLE)/Contents/MacOS $(BUNDLE)/Contents/Resources
	cp $(RELEASE_BIN) $(BUNDLE)/Contents/MacOS/$(APP_NAME)
	cp $(CLI_BIN) $(BUNDLE)/Contents/MacOS/vane-cli
	cp Resources/Info.plist $(BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" $(BUNDLE)/Contents/Info.plist
	/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(BUILD_NUM)" $(BUNDLE)/Contents/Info.plist
	cp Resources/AppIcon.icns $(BUNDLE)/Contents/Resources/AppIcon.icns
	strip -x $(BUNDLE)/Contents/MacOS/$(APP_NAME)
	strip -x $(BUNDLE)/Contents/MacOS/vane-cli
	codesign --force --sign - $(BUNDLE)/Contents/MacOS/vane-cli
	codesign --force --sign - $(BUNDLE)
	@echo "==> Built $(BUNDLE) ($(VERSION), build $(BUILD_NUM))"
	@du -sh $(BUNDLE)

package:
	./scripts/package-release.sh $(VERSION)

install: release
	rm -rf /Applications/$(APP_NAME).app
	/usr/bin/ditto $(BUNDLE) /Applications/$(APP_NAME).app
	@echo "==> Installed to /Applications/$(APP_NAME).app"

bench:
	@PID=$$(pgrep -x $(APP_NAME) | head -n 1); \
	if [ -z "$$PID" ]; then echo "$(APP_NAME) is not running"; exit 1; fi; \
	ps -o pid,rss,vsz,pcpu,comm -p $$PID

clean:
	swift package clean
	rm -rf dist
