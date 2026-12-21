#!/bin/bash
set -euo pipefail

# Avoid depending on the runner's machine-wide Xcode selection.
export DEVELOPER_DIR="${XCODE_APP_PATH:?Selected Xcode path is required}/Contents/Developer"
export PATH="$DEVELOPER_DIR/usr/bin:$PATH"
printf 'DEVELOPER_DIR=%s\n' "$DEVELOPER_DIR" >> "${GITHUB_ENV:?}"
printf '%s/usr/bin\n' "$DEVELOPER_DIR" >> "${GITHUB_PATH:?}"

xcodebuild -version
xcodebuild -downloadComponent MetalToolchain
if ! xcodebuild -showsdks | grep -q iphoneos; then
    xcodebuild -downloadPlatform iOS
fi
xcrun metal --version

# Build the host formatter before Xcode exports SDKROOT=iphoneos to its phases.
# Resolving this package also installs SwiftLint's prebuilt Mac artifact.
env -u SDKROOT swift build --package-path BuildTools -c release --product swiftformat
