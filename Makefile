.PHONY: all clean library example-app publish coverage help \
        run-example-app signing-server-start signing-server-stop signing-server-status \
        tests-with-server workspace-build test-library test-library-macos lint signing-server-wait signing-server-verify \
        test-summary coverage-lcov validate-version test-device device-setup signing-server-start-lan signing-server-test \
        package-swift update-package-swift create-release-tag docs \
        use-dev-package use-release-package spm-build

# Build configuration
CONFIGURATION := Release
SDK := iphoneos
# Default destination - can be overridden from command line
SIMULATOR_NAME ?= iPhone 18 Pro
DESTINATION ?= platform=iOS Simulator,name=$(SIMULATOR_NAME)
MACOS_DESTINATION ?= platform=macOS

# Phone test runs reach the signing server on this Mac over the LAN.
LAN_IP ?= $(shell ipconfig getifaddr en0 2>/dev/null)
MAC_HOST ?= $(shell scutil --get LocalHostName 2>/dev/null).local
SIGNING_SERVER_WAIT_URL ?= http://127.0.0.1:8080

# Where the signing server is built and run from, and where its output goes.
SIGNING_SERVER_DIR ?= SigningServer
SIGNING_SERVER_BIN ?= .build/debug/SigningServer
SIGNING_SERVER_LOG ?= $(CURDIR)/signing-server.log
# How long signing-server-start waits for the server to answer, in seconds. A
# first build of its dependencies takes most of it.
SIGNING_SERVER_START_TIMEOUT ?= 120

# Unit-test invocations for macOS build unsigned, so CI runners without a Mac
# Development certificate can still build and run the test bundles. A simulator
# build needs no certificate: it keeps its ad-hoc signature, and with it the
# TestHost keychain entitlement the keychain suites cannot run without.
# Usage: $(call test_code_sign_flags,<destination>)
UNSIGNED_TEST_FLAGS := CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" CODE_SIGN_ENTITLEMENTS=""
test_code_sign_flags = $(if $(findstring Simulator,$(1)),,$(UNSIGNED_TEST_FLAGS))

# Stops the signing server when the recipe line it opens ends, however it ends:
# success, a failed step or an interrupt.
STOP_SIGNING_SERVER_ON_EXIT = trap '$(MAKE) signing-server-stop' EXIT; trap 'exit 130' INT TERM

# Optional. Build the C2PAC framework from archives in this directory instead
# of downloading them from a c2pa-rs release. Expects the seven
# c2pa-<version>-<triple>.zip files exactly as upstream's
# `make release TARGET=<triple>` produces them; .github/scripts/build-c2pa-archives.sh
# builds that set from a c2pa-rs checkout. Run `make clean` when switching
# directories: Xcode may not re-run the framework build phase when only the
# archive contents changed.
C2PA_ARCHIVE_DIR ?=
C2PA_ARCHIVE_FLAGS := $(if $(C2PA_ARCHIVE_DIR),C2PA_ARCHIVE_DIR="$(abspath $(C2PA_ARCHIVE_DIR))",)

# Default target
all: workspace-build

# Lint the codebase
lint:
	@echo "Running SwiftLint..."
	@swiftlint lint --strict
	@echo "Linting completed."

# Build the C2PA multi-platform library (iOS device + iOS simulator + Mac Catalyst + macOS).
# Produces Library/Frameworks/C2PAC.xcframework and output/C2PAC.xcframework.zip.
#
# The recipe is one shell command, so `set -e` is what stops it at the first
# step that fails. Without it a failed platform build was followed by the
# remaining builds and the packaging steps, over whatever products an earlier
# build had left behind, and the target still succeeded.
library:
	@echo "Building C2PA multi-platform library (iOS device + iOS simulator + Mac Catalyst + macOS)..."
	@set -e; \
	SYMROOT=$$(xcodebuild -workspace C2PA.xcworkspace -scheme Library -showBuildSettings 2>/dev/null | grep "^    SYMROOT = " | head -1 | sed 's/.*SYMROOT = //'); \
	echo "Build root: $$SYMROOT"; \
	echo "Building for iOS device..."; \
	xcodebuild -workspace C2PA.xcworkspace -scheme Library -configuration $(CONFIGURATION) -destination "generic/platform=iOS" $(C2PA_ARCHIVE_FLAGS) build; \
	echo "Building for iOS simulator..."; \
	xcodebuild -workspace C2PA.xcworkspace -scheme Library -configuration $(CONFIGURATION) -destination "generic/platform=iOS Simulator" $(C2PA_ARCHIVE_FLAGS) build; \
	echo "Building for Mac Catalyst..."; \
	xcodebuild -workspace C2PA.xcworkspace -scheme Library -configuration $(CONFIGURATION) -destination "generic/platform=macOS,variant=Mac Catalyst" $(C2PA_ARCHIVE_FLAGS) build; \
	echo "Building for macOS..."; \
	xcodebuild -workspace C2PA.xcworkspace -scheme Library -configuration $(CONFIGURATION) -destination "generic/platform=macOS" $(C2PA_ARCHIVE_FLAGS) build; \
	echo "Creating XCFramework from all platform builds..."; \
	DEVICE_DIR="$$SYMROOT/$(CONFIGURATION)-iphoneos"; \
	SIMULATOR_DIR="$$SYMROOT/$(CONFIGURATION)-iphonesimulator"; \
	CATALYST_DIR="$$SYMROOT/$(CONFIGURATION)-maccatalyst"; \
	MACOS_DIR="$$SYMROOT/$(CONFIGURATION)"; \
	if [ -d "$$DEVICE_DIR/C2PAC.framework" ] && [ -d "$$SIMULATOR_DIR/C2PAC.framework" ] && [ -d "$$CATALYST_DIR/C2PAC.framework" ] && [ -d "$$MACOS_DIR/C2PAC.framework" ]; then \
		mkdir -p Library/Frameworks; \
		rm -rf Library/Frameworks/C2PAC.xcframework; \
		xcodebuild -create-xcframework \
			-framework "$$DEVICE_DIR/C2PAC.framework" \
			-framework "$$SIMULATOR_DIR/C2PAC.framework" \
			-framework "$$CATALYST_DIR/C2PAC.framework" \
			-framework "$$MACOS_DIR/C2PAC.framework" \
			-output Library/Frameworks/C2PAC.xcframework; \
		echo "C2PAC.xcframework created in Library/Frameworks/"; \
		echo "Packaging XCFramework for distribution..."; \
		mkdir -p output; \
		rm -rf output/C2PAC.xcframework output/C2PAC.xcframework.zip; \
		cp -R Library/Frameworks/C2PAC.xcframework output/; \
		cd output; \
		zip -ry C2PAC.xcframework.zip C2PAC.xcframework > /dev/null; \
		echo "XCFramework packaged to output/C2PAC.xcframework.zip"; \
	else \
		echo "::error::Failed to find frameworks for all platforms"; \
		echo "Device framework: $$DEVICE_DIR/C2PAC.framework"; \
		ls -la "$$DEVICE_DIR" 2>/dev/null || echo "Device directory not found"; \
		echo "Simulator framework: $$SIMULATOR_DIR/C2PAC.framework"; \
		ls -la "$$SIMULATOR_DIR" 2>/dev/null || echo "Simulator directory not found"; \
		echo "Catalyst framework: $$CATALYST_DIR/C2PAC.framework"; \
		ls -la "$$CATALYST_DIR" 2>/dev/null || echo "Catalyst directory not found"; \
		echo "macOS framework: $$MACOS_DIR/C2PAC.framework"; \
		ls -la "$$MACOS_DIR" 2>/dev/null || echo "macOS directory not found"; \
		exit 1; \
	fi
	@echo "Library build completed."


# Build entire workspace
workspace-build: library
	@echo "Building entire workspace..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme Library -destination '$(DESTINATION)' $(call test_code_sign_flags,$(DESTINATION)) build-for-testing
	@xcodebuild -workspace C2PA.xcworkspace -scheme ExampleApp -configuration $(CONFIGURATION) -destination '$(DESTINATION)' build
	@echo "Workspace build completed."

# Build ExampleApp
example-app: library
	@echo "Building ExampleApp..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme ExampleApp -configuration $(CONFIGURATION) -destination '$(DESTINATION)' build
	@echo "ExampleApp build completed."

# Run library tests only
test-library: library
	@echo "Running library unit tests..."
	@rm -rf TestResults.xcresult
	@xcodebuild test \
		-workspace C2PA.xcworkspace \
		-scheme Library \
		-testPlan C2PATests \
		-destination '$(DESTINATION)' \
		-resultBundlePath TestResults.xcresult \
		-enableCodeCoverage YES \
		$(call test_code_sign_flags,$(DESTINATION)) \
		$(C2PA_ARCHIVE_FLAGS)
	@echo "Library tests completed."

# Run library tests on macOS
test-library-macos:
	@echo "Building C2PA library for macOS..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme Library -configuration $(CONFIGURATION) -destination '$(MACOS_DESTINATION)' $(call test_code_sign_flags,$(MACOS_DESTINATION)) $(C2PA_ARCHIVE_FLAGS) build
	@echo "Running library unit tests on macOS..."
	@rm -rf TestResults.xcresult
	@xcodebuild test \
		-workspace C2PA.xcworkspace \
		-scheme Library \
		-testPlan C2PATests \
		-destination '$(MACOS_DESTINATION)' \
		-resultBundlePath TestResults.xcresult \
		-enableCodeCoverage YES \
		$(call test_code_sign_flags,$(MACOS_DESTINATION)) \
		$(C2PA_ARCHIVE_FLAGS)
	@echo "macOS library tests completed."

# Quick test run (alias for test-library)
test: test-library

# Generate code coverage report
coverage: library
	@echo "Running tests with coverage..."
	@rm -rf TestResults.xcresult
	@xcodebuild test \
		-workspace C2PA.xcworkspace \
		-scheme Library \
		-testPlan C2PATests \
		-configuration Debug \
		-enableCodeCoverage YES \
		-destination '$(DESTINATION)' \
		-resultBundlePath TestResults.xcresult
	@echo "Coverage report generated."

# Run the library tests on a connected device, where the Secure Enclave,
# keychain and signing-server suites always run. Signing stays on: the host app
# needs its keychain entitlement. The signing server is started on the LAN for
# the run and stopped when it ends, including when a step fails or the run is
# interrupted. List devices with `xcrun xctrace list devices`.
test-device: export TEST_RUNNER_C2PA_REQUIRE_SIGNING_SERVER = 1
test-device:
	@if [ -z "$(DEVICE_ID)" ]; then echo "DEVICE_ID is required (xcrun xctrace list devices)"; exit 1; fi
	@rm -rf TestResults.xcresult
	@$(STOP_SIGNING_SERVER_ON_EXIT); \
	$(MAKE) device-setup signing-server-start-lan && \
	$(MAKE) signing-server-wait SIGNING_SERVER_WAIT_URL=http://$(LAN_IP):8080 && \
	xcodebuild test \
		-workspace C2PA.xcworkspace \
		-scheme Library \
		-testPlan C2PATests \
		-destination 'platform=iOS,id=$(DEVICE_ID)' \
		-resultBundlePath TestResults.xcresult \
		-allowProvisioningUpdates \
		$(C2PA_ARCHIVE_FLAGS)

# Point device builds at this Mac's signing server. The URL lands in the
# gitignored Configurations/Local.xcconfig, which TestHost's Info.plist reads;
# xcconfig treats // as a comment, hence http:/$$()/. Only that one setting is
# rewritten: every other override in the file is kept.
device-setup:
	@if [ "$(MAC_HOST)" = ".local" ]; then echo "Could not read this Mac's LocalHostName (scutil)"; exit 1; fi
	@config=Configurations/Local.xcconfig; touch "$$config"; \
	kept=$$(grep -v '^[[:space:]]*SIGNING_SERVER_DEVICE_URL[[:space:]]*=' "$$config"); \
	{ if [ -n "$$kept" ]; then printf '%s\n' "$$kept"; fi; \
	  printf 'SIGNING_SERVER_DEVICE_URL = http:/$$()/%s:8080\n' "$(MAC_HOST)"; } > "$$config"
	@echo "Device runs will use http://$(MAC_HOST):8080"

# Run example app
run-example-app: example-app
	@echo "Running example app..."
	@xcrun simctl boot "$(SIMULATOR_NAME)" || true
	@xcrun simctl install "$(SIMULATOR_NAME)" "$(shell xcodebuild -workspace C2PA.xcworkspace -scheme ExampleApp -configuration Debug -showBuildSettings | grep -m 1 'BUILT_PRODUCTS_DIR' | cut -d '=' -f 2 | xargs)/ExampleApp.app"
	@xcrun simctl launch "$(SIMULATOR_NAME)" org.contentauth.ExampleApp

# Archive library for distribution
publish: library
	@echo "Archiving library..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme Library -configuration Release archive
	@echo "Library archived. Ready for distribution."

# Swap Package.swift to use the local Library/Frameworks/C2PAC.xcframework
# (so a downstream Mac/iOS app can consume this checkout directly via SPM
# "Add Local Package" without requiring a published release).
use-dev-package:
	@if [ ! -f Package.release.swift.bak ]; then \
		cp Package.swift Package.release.swift.bak; \
		echo "Backed up release Package.swift -> Package.release.swift.bak"; \
	fi
	@cp Package.dev.swift Package.swift
	@echo "Package.swift now points at local Library/Frameworks/C2PAC.xcframework"
	@echo "Run 'make library' first if the XCFramework does not yet exist."
	@echo "Run 'make use-release-package' to restore the release manifest."

# Restore Package.swift to the release variant (URL-based binary target).
use-release-package:
	@if [ -f Package.release.swift.bak ]; then \
		mv Package.release.swift.bak Package.swift; \
		echo "Package.swift restored to release variant (URL-based binary target)"; \
	else \
		echo "No backup at Package.release.swift.bak; assuming Package.swift is already the release variant."; \
	fi

# Build the C2PA target through SPM against the local XCFramework, the way a
# package consumer does. Run 'make library' first. If Package.swift is the
# release manifest it is swapped for the build and restored afterwards, whether
# or not the build succeeds; a checkout already in dev mode is left in dev mode.
spm-build:
	@if [ -f Package.release.swift.bak ]; then \
		swift build --target C2PA; \
	else \
		$(MAKE) use-dev-package; \
		swift build --target C2PA; status=$$?; \
		$(MAKE) use-release-package; \
		exit $$status; \
	fi

# Validate version format (expects VERSION environment variable)
validate-version:
	@echo "Validating version format..."
	@if [ -z "$(VERSION)" ]; then \
		echo "::error::VERSION environment variable is required"; \
		exit 1; \
	fi
	@if ! echo "$(VERSION)" | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+(\.[0-9]+)?)?$$' > /dev/null; then \
		echo "::error::Version must be in format vX.Y.Z or vX.Y.Z-pre.N (e.g., v1.0.0 or v0.9.0-beta.7)"; \
		exit 1; \
	fi
	@echo "Version $(VERSION) is valid."


# Compute checksum for XCFramework
compute-checksum:
	@echo "Computing checksum for XCFramework..."
	@if [ -f "output/C2PAC.xcframework.zip" ]; then \
		cd output && swift package compute-checksum C2PAC.xcframework.zip; \
	else \
		echo "::error::C2PAC.xcframework.zip not found in output directory"; \
		exit 1; \
	fi

# Package Swift sources
package-swift:
	@echo "Packaging Swift sources..."
	@if [ -d "Library/Sources" ]; then \
		mkdir -p output/C2PA-Swift/Sources/C2PA; \
		cp -R Library/Sources/*.swift output/C2PA-Swift/Sources/C2PA/; \
		cd output && zip -r C2PA-Swift-Package.zip C2PA-Swift/; \
		echo "Swift sources packaged successfully"; \
	else \
		echo "Swift sources packaged (skipped - no sources found)"; \
	fi

# Update Package.swift for release (in-place update)
update-package-swift:
	@echo "Updating Package.swift for release..."
	@if [ -z "$(VERSION)" ]; then \
		echo "::error::VERSION environment variable is required"; \
		exit 1; \
	fi
	@if [ -z "$(CHECKSUM)" ]; then \
		echo "::error::CHECKSUM environment variable is required"; \
		exit 1; \
	fi
	@if [ -z "$(GITHUB_REPOSITORY)" ]; then \
		echo "::error::GITHUB_REPOSITORY environment variable is required"; \
		exit 1; \
	fi
	@if [ -f "Package.swift" ]; then \
		sed -i '' 's#https://github.com/[^/]*/[^/]*/releases/download/v[^/]*/C2PAC.xcframework.zip#https://github.com/$(GITHUB_REPOSITORY)/releases/download/$(VERSION)/C2PAC.xcframework.zip#g' Package.swift; \
		sed -i '' 's#checksum: "[a-f0-9]\{64\}"#checksum: "$(CHECKSUM)"#g' Package.swift; \
		echo "Package.swift updated successfully for release $(VERSION)"; \
	else \
		echo "::error::Package.swift not found"; \
		exit 1; \
	fi

# Tests with signing server
# The server is required here, so the test plan's reachability gate fails the
# run instead of skipping the server suites when it is down. The server is
# stopped when the run ends, including when it never became ready.
tests-with-server: export TEST_RUNNER_C2PA_REQUIRE_SIGNING_SERVER = 1
tests-with-server:
	@$(STOP_SIGNING_SERVER_ON_EXIT); \
	$(MAKE) signing-server-start signing-server-wait && $(MAKE) test-library

# Start the signing server (setup is handled by Xcode scheme) and wait until it
# answers. A server already on the port would be tested in its place, with
# whatever code it was built from, so that is refused.
signing-server-start:
	@if curl -sf --max-time 2 -o /dev/null http://127.0.0.1:8080/health; then \
		echo "Something already answers at http://127.0.0.1:8080; run make signing-server-stop first"; \
		exit 1; \
	fi
	@echo "Building and starting signing server..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme SigningServer -configuration Debug build
	@cd "$(SIGNING_SERVER_DIR)" || exit 1; \
	SIGNING_SERVER_URL=http://127.0.0.1:8080 SIGNING_SERVER_TOKEN=test-bearer-token-12345 nohup $(SIGNING_SERVER_BIN) > "$(SIGNING_SERVER_LOG)" 2>&1 &
	@waited=0; \
	until curl -sf --max-time 2 -o /dev/null http://127.0.0.1:8080/health; do \
		if [ $$waited -ge $(SIGNING_SERVER_START_TIMEOUT) ]; then \
			echo "The signing server did not answer within $(SIGNING_SERVER_START_TIMEOUT) seconds. The end of $(SIGNING_SERVER_LOG):"; \
			tail -n 20 "$(SIGNING_SERVER_LOG)"; \
			exit 1; \
		fi; \
		sleep 1; \
		waited=$$((waited + 1)); \
	done
	@echo "Server running at http://127.0.0.1:8080 with bearer token authentication"

# Run the signing server's own tests
signing-server-test:
	swift test --package-path $(SIGNING_SERVER_DIR)

# Start the signing server on the LAN, for a phone test run
signing-server-start-lan:
	@if [ -z "$(LAN_IP)" ]; then echo "No LAN address on en0; pass LAN_IP=<address>"; exit 1; fi
	@echo "Building and starting signing server on $(LAN_IP)..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme SigningServer -configuration Debug build
	@cd "$(SIGNING_SERVER_DIR)" || exit 1; \
	SIGNING_SERVER_HOST=$(LAN_IP) SIGNING_SERVER_URL=http://$(MAC_HOST):8080 SIGNING_SERVER_TOKEN=test-bearer-token-12345 nohup $(SIGNING_SERVER_BIN) > "$(SIGNING_SERVER_LOG)" 2>&1 &
	@echo "Server running at http://$(MAC_HOST):8080 ($(LAN_IP)) with bearer token authentication"

# Stop the signing server
signing-server-stop:
	@echo "Stopping signing server..."
	@pkill -f "SigningServer" || true
	@pkill -f ".build/debug/SigningServer" || true
	@echo "Server stopped."

# Check signing server status
signing-server-status:
	@echo "Checking signing server status..."
	@ps aux | grep -v grep | grep "SigningServer" || echo "Server is not running"

# Wait for signing server to be ready
signing-server-wait:
	@echo "Waiting for signing server to be ready..."
	@max_attempts=30; \
	attempt=0; \
	while [ $$attempt -lt $$max_attempts ]; do \
		if curl -s $(SIGNING_SERVER_WAIT_URL)/health > /dev/null 2>&1; then \
			echo "Signing server is ready"; \
			break; \
		fi; \
		echo "Waiting for server... (attempt $$((attempt + 1))/$$max_attempts)"; \
		sleep 2; \
		attempt=$$((attempt + 1)); \
	done; \
	if [ $$attempt -eq $$max_attempts ]; then \
		echo "Server failed to start after $$max_attempts attempts"; \
		exit 1; \
	fi

# Verify signing server endpoints
signing-server-verify:
	@echo "Testing server endpoints..."
	@curl -v http://127.0.0.1:8080/health || echo "Health check failed"
	@echo ""
	@echo "Server is listening on:"
	@lsof -i :8080 || echo "No process on port 8080"

# Generate test summary from xcresult
test-summary:
	@echo "Generating test summary..."
	@if [ -d "TestResults.xcresult" ]; then \
		echo "=== Test Summary ==="; \
		xcrun xcresulttool get test-results summary --path TestResults.xcresult || true; \
		echo ""; \
		echo "=== Test Results ==="; \
		xcrun xcresulttool get test-results tests --path TestResults.xcresult || true; \
		echo ""; \
		echo "Test results available in TestResults.xcresult"; \
	else \
		echo "TestResults.xcresult not found"; \
		echo "Run 'make test-library' first to generate test results"; \
	fi

# Export coverage to LCOV format
coverage-lcov:
	@echo "Exporting coverage to LCOV and JSON formats..."
	@if [ ! -d "TestResults.xcresult" ]; then \
		echo "ERROR: TestResults.xcresult not found. Run tests first with 'make test-library'"; \
		exit 1; \
	fi
	@echo "Finding coverage data in xcresult bundle..."
	@PROFDATA_PATH=$$(find TestResults.xcresult -name "*.profdata" -type f 2>/dev/null | head -1); \
	if [ -z "$$PROFDATA_PATH" ]; then \
		echo "Trying DerivedData for profdata..."; \
		DERIVED_DATA=$$(xcodebuild -workspace C2PA.xcworkspace -scheme Library -showBuildSettings | grep -m 1 'BUILT_PRODUCTS_DIR' | cut -d '=' -f 2 | xargs | sed 's|/Build/Products.*||'); \
		PROFDATA_PATH=$$(find "$$DERIVED_DATA" -path "*/Build/ProfileData/*/Coverage.profdata" -type f 2>/dev/null | head -1); \
	fi; \
	echo "Coverage.profdata path: $$PROFDATA_PATH"; \
	BINARY_PATH=$$(find TestResults.xcresult -path "*/Products/Debug-iphonesimulator/C2PA.framework/C2PA" -type f 2>/dev/null | head -1); \
	if [ -z "$$BINARY_PATH" ]; then \
		echo "Trying to find test binary..."; \
		BINARY_PATH=$$(find TestResults.xcresult -name "*.xctest" -type d 2>/dev/null | head -1); \
		if [ -n "$$BINARY_PATH" ]; then \
			BINARY_NAME=$$(basename "$$BINARY_PATH" .xctest); \
			BINARY_PATH="$$BINARY_PATH/$$BINARY_NAME"; \
		fi; \
	fi; \
	if [ -z "$$BINARY_PATH" ]; then \
		echo "Trying DerivedData for binary..."; \
		DERIVED_DATA=$$(xcodebuild -workspace C2PA.xcworkspace -scheme Library -showBuildSettings | grep -m 1 'BUILT_PRODUCTS_DIR' | cut -d '=' -f 2 | xargs | sed 's|/Build/Products.*||'); \
		BINARY_PATH=$$(find "$$DERIVED_DATA" -path "*/C2PATests.xctest/C2PATests" -o -path "*/LibraryTests.xctest/LibraryTests" -type f 2>/dev/null | head -1); \
	fi; \
	echo "Binary path: $$BINARY_PATH"; \
	if [ -n "$$PROFDATA_PATH" ] && [ -n "$$BINARY_PATH" ] && [ -f "$$PROFDATA_PATH" ] && [ -f "$$BINARY_PATH" ]; then \
		echo "Generating LCOV format..."; \
		xcrun llvm-cov export \
			-format=lcov \
			-instr-profile="$$PROFDATA_PATH" \
			"$$BINARY_PATH" \
			> coverage.lcov 2>/dev/null; \
		if [ -s "coverage.lcov" ]; then \
			echo "LCOV coverage report generated ($$(wc -c < coverage.lcov) bytes)"; \
		else \
			echo "LCOV generation failed"; \
		fi; \
		echo "Generating JSON format..."; \
		xcrun xccov view --report --json TestResults.xcresult > coverage.json 2>/dev/null || true; \
		if [ -s "coverage.json" ]; then \
			echo "JSON coverage report generated ($$(wc -c < coverage.json) bytes)"; \
		fi; \
	else \
		echo "Could not find profdata or binary, using xccov for JSON only..."; \
		xcrun xccov view --report --json TestResults.xcresult > coverage.json 2>/dev/null || true; \
		if [ -s "coverage.json" ]; then \
			echo "JSON coverage report generated ($$(wc -c < coverage.json) bytes)"; \
		fi; \
	fi

# Clean test and coverage artifacts
clean-coverage:
	@echo "Cleaning test and coverage artifacts..."
	@rm -rf TestResults.xcresult
	@rm -f coverage.json coverage.lcov coverage.txt
	@rm -f coverage-*.lcov
	@rm -f signing-server.log
	@echo "Test artifacts cleaned."

# Clean build artifacts
clean:
	@echo "Cleaning build artifacts..."
	@xcodebuild -workspace C2PA.xcworkspace -scheme Library clean
	@xcodebuild -workspace C2PA.xcworkspace -scheme ExampleApp clean
	@xcodebuild -workspace C2PA.xcworkspace -scheme SigningServer clean
	@rm -rf SigningServer/.build
	@rm -rf build
	@rm -rf Library/Frameworks/C2PAC.xcframework
	@rm -rf output
	@$(MAKE) clean-coverage
	@echo "Clean complete."

# Build documentation using xcodebuild
docs:
	@echo "Building documentation..."
	@xcodebuild docbuild \
		-workspace C2PA.xcworkspace \
		-scheme Library \
		-destination '$(DESTINATION)' \
		-derivedDataPath .build/DerivedData
	@echo "Documentation built successfully."
	@echo "To view the documentation, open:"
	@echo ".build/DerivedData/Build/Products/Debug-iphonesimulator/C2PA.doccarchive"

.PHONY: docs-versioned

docs-versioned:
	bash .github/scripts/generate-versioned-docs.sh

.PHONY: update-schemas

# Regenerate the c2pa-rs JSON schemas the schema conformance tests check against.
# Run after changing C2PA_VERSION in Configurations/Base.xcconfig.
update-schemas:
	bash .github/scripts/update-schemas.sh

# Help target
help:
	@echo "Available targets:"
	@echo "  make docs-versioned - Build versioned DocC documentation from published releases"
	@echo "  make update-schemas - Regenerate the c2pa-rs JSON schemas the conformance tests check against (after changing C2PA_VERSION)"
	@echo "  make              - Build the library (default)"
	@echo "  make lint         - Run SwiftLint on the codebase"
	@echo "  make library      - Build multi-platform XCFramework (iOS device + simulator + Mac Catalyst + macOS)"
	@echo "  make use-dev-package - Swap Package.swift to local-path variant (for testing this checkout as a SPM dependency)"
	@echo "  make use-release-package - Restore Package.swift to URL-based release variant"
	@echo "  make spm-build    - Build the C2PA target through SPM against the local XCFramework"
	@echo "  make example-app  - Build the ExampleApp"
	@echo "  make workspace-build - Build entire workspace"
	@echo "  make test-library - Run library unit tests only (iOS)"
	@echo "  make test-library-macos - Run library unit tests on macOS"
	@echo "  C2PA_ARCHIVE_DIR=<dir> - With library/test-library/test-library-macos targets: build C2PAC from local c2pa archives instead of a release"
	@echo "  make test-device DEVICE_ID=<id> - Run library tests on a connected device"
	@echo "  make test-summary - Generate test summary from xcresult"
	@echo "  make coverage     - Generate test coverage report"
	@echo "  make coverage-lcov - Export coverage to LCOV format"
	@echo "  make run-example-app - Build and run the example app in simulator"
	@echo "  make publish      - Prepare library for publishing"
	@echo "  make validate-version - Validate version format (VERSION=vX.Y.Z or vX.Y.Z-pre.N)"
	@echo "  make compute-checksum - Compute checksum for XCFramework"
	@echo "  make package-swift - Package Swift sources"
	@echo "  make update-package-swift - Update Package.swift for release"
	@echo "  make signing-server-start - Start the signing server and wait until it answers (SIGNING_SERVER_START_TIMEOUT, default 120 s)"
	@echo "  make signing-server-test - Run the signing server's own tests"
	@echo "  make signing-server-start-lan - Start the signing server on the LAN (phone runs)"
	@echo "  make device-setup - Point device builds at this Mac's signing server"
	@echo "  make signing-server-stop  - Stop the signing server"
	@echo "  make signing-server-status - Check server status"
	@echo "  make signing-server-wait - Wait for server to be ready"
	@echo "  make signing-server-verify - Verify server endpoints"
	@echo "  make tests-with-server - Run tests with signing server"
	@echo "  make clean-coverage - Clean test and coverage artifacts"
	@echo "  make clean        - Clean all build artifacts"
	@echo "  make docs         - Build API documentation"
	@echo "  make help         - Show this help message"
