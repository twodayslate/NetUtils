#!/bin/bash
set -euo pipefail

# Build the host formatter before Xcode exports SDKROOT=iphoneos to its phases.
# Resolving this package also installs SwiftLint's prebuilt Mac artifact.
env -u SDKROOT swift build --package-path BuildTools -c release --product swiftformat
