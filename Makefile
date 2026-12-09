# Copyright 2022 Charlie Chiang
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Setup make
include makefiles/common.mk

# Settings for this subproject
# Entry file, containing func main
ENTRY           := ./cmd/batt
# All supported platforms for binary distribution
BIN_PLATFORMS   := darwin/arm64
# Binary basename (.exe will be automatically added when building for Windows)
BIN             := brim
# macOS specific settings
MACOSX_DEPLOYMENT_TARGET ?= 14.0

# Setup make variables
include makefiles/consts.mk

# Setup common targets
include makefiles/targets.mk

# Optional local overrides (gitignored), e.g. fixed macOS SIGN_IDENTITY
-include makefiles/local.mk

# Swift app sources (built by `make swift-app` / `make app`)
SWIFT_APP_DIR       := app
# App bundle assembled by `make app`
APP_BUNDLE_NAME     := Brim
APP_BUNDLE          := $(DIST)/$(APP_BUNDLE_NAME).app
APP_BUNDLE_TEMPLATE := hack/boilerplates/$(APP_BUNDLE_NAME).app
# Signing identity for `make app` (`-` = ad-hoc; override in makefiles/local.mk or env)
SIGN_IDENTITY       ?= -

lint: # @HELP run golangci-lint
lint:
	bash build/lint.sh

test: # @HELP run all Go tests
test:
	go test -race ./...

swift-app: # @HELP build the Swift menu bar app (requires app/Package.swift)
swift-app:
	@if [ ! -f "$(SWIFT_APP_DIR)/Package.swift" ]; then \
		echo "error: $(SWIFT_APP_DIR)/Package.swift is missing; the Swift app sources are not present in this checkout" >&2; \
		echo "error: copy the app/ directory next to the Go sources, or run 'make build' for the CLI only" >&2; \
		exit 1; \
	fi
	cd "$(SWIFT_APP_DIR)" && swift build -c release

app: # @HELP build the Brim.app bundle (Go daemon + Swift app)
app: build swift-app
	rm -rf "$(APP_BUNDLE)"
	cp -r "$(APP_BUNDLE_TEMPLATE)" "$(APP_BUNDLE)"
	export version=$$(echo "$(VERSION)" | sed 's/v//g') && sed -i '' "s|BRIM_VERSION|$$version|g" "$(APP_BUNDLE)/Contents/Info.plist"
	mkdir -p "$(APP_BUNDLE)/Contents/MacOS"
	mkdir -p "$(APP_BUNDLE)/Contents/Helpers"
	cp "$(DIST)/$(BIN_BASENAME)" "$(APP_BUNDLE)/Contents/Helpers/brim-daemon"
	chmod 755 "$(APP_BUNDLE)/Contents/Helpers/brim-daemon"
	swift_bin_dir=$$(cd "$(SWIFT_APP_DIR)" && swift build -c release --show-bin-path) && \
		cp "$$swift_bin_dir/Brim" "$(APP_BUNDLE)/Contents/MacOS/$(APP_BUNDLE_NAME)" && \
		bash build/package-app-intents.sh "$(APP_BUNDLE)/Contents" "$$swift_bin_dir" "$(MACOSX_DEPLOYMENT_TARGET)"
	echo "# SIGN signing $(APP_BUNDLE) with identity: $(SIGN_IDENTITY)"
	codesign --force --sign "$(SIGN_IDENTITY)" "$(APP_BUNDLE)/Contents/Helpers/brim-daemon"
	codesign --force --sign "$(SIGN_IDENTITY)" "$(APP_BUNDLE)"
	codesign --verify --deep --strict "$(APP_BUNDLE)"

install: # @HELP build, sign, install to /Applications/Brim.app, and launch
install: app
	pkill -x "$(APP_BUNDLE_NAME)" 2>/dev/null || true
	sleep 0.5
	rm -rf "/Applications/$(APP_BUNDLE_NAME).app"
	ditto "$(APP_BUNDLE)" "/Applications/$(APP_BUNDLE_NAME).app"
	codesign --verify --deep --strict "/Applications/$(APP_BUNDLE_NAME).app"
	open -a "/Applications/$(APP_BUNDLE_NAME).app"

dmg: # @HELP build a distributable Brim-<version>.dmg
dmg: app
	cd "$(DIST)" && create-dmg --volname "$(APP_BUNDLE_NAME)" --app-drop-link 360 130 --icon "$(APP_BUNDLE_NAME)" 130 130 --format ULMO "$(APP_BUNDLE_NAME)-$(VERSION).dmg" "$(APP_BUNDLE_NAME).app"
